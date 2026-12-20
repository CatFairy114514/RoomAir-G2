// G2 full only. The original UI and sensors remain independent of cloud availability.
#include "air_core.h"
#include "roots.h"
#include <esp_http_client.h>
#include <esp_heap_caps.h>
#include <esp_system.h>
#include <mbedtls/ssl.h>
#include <mbedtls/pk.h>
#include <mbedtls/sha256.h>
#include <mbedtls/platform_util.h>
#include <mbedtls/x509_crt.h>
#include <nvs.h>
#include <time.h>
#if !defined(CONFIG_MBEDTLS_CERTIFICATE_BUNDLE) || !defined(CONFIG_ESP_TLS_USING_MBEDTLS)
#error "Unsupported TLS configuration"
#endif
namespace air {
#include "air_tls.inc"
#include "air_control.inc"

static portMUX_TYPE lock=portMUX_INITIALIZER_UNLOCKED;
static Outbox outbox;
static Record record={};
static std::atomic<bool> enabled{false},ready{false},paused{true},storageError{false};
static bool inhibited=true;
static char challenge[33]={};
static uint32_t lastMinute=0;
struct Counters {
  uint32_t sent=0, failures=0, sampled=0, acknowledged=0, lowMemory=0;
  uint32_t lowWater=0, attempts=0;
  int status=-1;
};
static Counters stats;

static void newNonce() {
  uint8_t rnd[16]; esp_fill_random(rnd,sizeof(rnd)); hex(rnd,sizeof(rnd),challenge);
}
static bool loadRecord(Record &r) {
  nvs_handle_t h;
  esp_err_t err=nvs_open("roomair2",NVS_READONLY,&h);
  if(err==ESP_ERR_NVS_NOT_FOUND)return true;
  if(err!=ESP_OK)return false;
  size_t size=sizeof(r);
  err=nvs_get_blob(h,"relay",&r,&size);
  nvs_close(h);
  return err==ESP_ERR_NVS_NOT_FOUND || (err==ESP_OK && size==sizeof(r) && sound(r));
}
static bool saveRecord(const Record& r) {
  if(!sound(r))return false;
  nvs_handle_t h;
  if(nvs_open("roomair2",NVS_READWRITE,&h)!=ESP_OK)return false;
  bool ok=nvs_set_blob(h,"relay",&r,sizeof(r))==ESP_OK && nvs_commit(h)==ESP_OK;
  nvs_close(h);
  Record check={};
  ok=ok && loadRecord(check) && !memcmp(&check,&r,sizeof(r));
  mbedtls_platform_zeroize(&check,sizeof(check));
  return ok;
}
static void replace(const Record& r){
  enabled.store(false);
  record=r;
  portENTER_CRITICAL(&lock);
  outbox.clear(); lastMinute=0;
  portEXIT_CRITICAL(&lock);
  enabled.store(sound(r)&&r.enabled&&!inhibited&&!storageError.load());
}
static bool clearForReset(){
  Lease op(Changing);
  if(!op)return false;
  nvs_handle_t h;
  esp_err_t err=nvs_open("roomair2",NVS_READONLY,&h);
  if(err==ESP_OK){
    nvs_close(h);
    if(nvs_open("roomair2",NVS_READWRITE,&h)!=ESP_OK)return false;
    err=nvs_erase_key(h,"relay");
    bool ok=(err==ESP_ERR_NVS_NOT_FOUND || err==ESP_OK) && nvs_commit(h)==ESP_OK;
    nvs_close(h);
    if(!ok)return false;
  } else if(err!=ESP_ERR_NVS_NOT_FOUND)return false;
  storageError.store(false); replace(Record{}); newNonce();
  return true;
}
static bool hasRoom(bool first) {
  constexpr uint32_t flags=MALLOC_CAP_INTERNAL|MALLOC_CAP_8BIT;
  return enough(heap_caps_get_free_size(flags),heap_caps_get_largest_free_block(flags),first);
}
static void noteMemory() {
  portENTER_CRITICAL(&lock); ++stats.lowMemory; portEXIT_CRITICAL(&lock);
}
// No locks shared with the sensor driver or web server are held during network I/O.
// Lease excludes endpoint changes and firmware update transactions. Callers never wait on it.
static unsigned service(Retry &retry){
  if(!enabled.load()||paused.load()||otaActive||rebootAt)return 1;
  Lease lease(Sending);
  if(!lease || !enabled.load() || paused.load() || otaActive || rebootAt ||
     WiFi.status()!=WL_CONNECTED || !saneClock(sensorUtc()))return 1;
  Frame f={};
  portENTER_CRITICAL(&lock); bool pending=outbox.peek(f); portEXIT_CRITICAL(&lock);
  if(!pending)return 1;
  if(!hasRoom(false)){ noteMemory(); return 10; }
  const int code=post(f,record);
  const uint32_t watermark=uxTaskGetStackHighWaterMark(nullptr);
  portENTER_CRITICAL(&lock);
  ++stats.attempts; stats.status=code; stats.lowWater=watermark;
  if(code==204){++stats.sent; stats.acknowledged=f.utc;}else ++stats.failures;
  outbox.settle(f.utc,code);
  portEXIT_CRITICAL(&lock);
  return retry.delaySeconds(code);
}
static void uploader(void*){
  Retry retry;
  for(;;)vTaskDelay(pdMS_TO_TICKS(service(retry)*1000u));
}
static void poll(uint32_t now) {
  static const bool pressed=digitalRead(34)==LOW;
  static const esp_reset_reason_t reason=esp_reset_reason();
  static bool bootDelay=true,taskCreated=false;
  static uint32_t pollAt=0;
  bool block=!web || otaActive || rebootAt || configRecovery;
  paused.store(block);
  if(block)return;
  if(!ready.load()){
    if(now<5000)return;
    Lease op(Changing);
    if(!op)return;
    inhibited=!allowedBoot(pressed,reason==ESP_RST_POWERON || reason==ESP_RST_SW);
    Record saved={};
    if(!loadRecord(saved)){
      storageError.store(true); saved=Record{};
    }
    replace(saved);
    mbedtls_platform_zeroize(&saved,sizeof(saved));
    newNonce(); ready.store(true);
  }
  if(bootDelay){if(now<90000)return; bootDelay=false; pollAt=now;}
  if(!due(now,pollAt))return;
  pollAt=now+1000;
  if(!enabled.load())return;
  const uint64_t utc=sensorUtc();
  if(!saneClock(utc))return;
  Frame f={}; f.utc=uint32_t(utc);
  const Sensor order[]={TEMPERATURE,HUMIDITY,CO2,PM25,PM10,TVOC};
  static_assert(sizeof(order)/sizeof(order[0])==channels,"channels");
  for(unsigned i=0;i<channels;++i)f.set(i,readings[order[i]],now,sensorPresent(order[i]));
  portENTER_CRITICAL(&lock);
  if(enabled.load() && dueMinute(utc,lastMinute) && outbox.push(f)){
    lastMinute=uint32_t(utc/60); stats.sampled=f.utc;
  }
  portEXIT_CRITICAL(&lock);
  if(!taskCreated && WiFi.status()==WL_CONNECTED){
    if(!hasRoom(true)){noteMemory();return;}
    taskCreated=xTaskCreate(uploader,"air-send",12288,nullptr,1,nullptr)==pdPASS;
    if(!taskCreated)noteMemory();
  }
}
static esp_err_t reply(httpd_req_t* req,const char* status,const char* body) {
  httpd_resp_set_status(req,status); httpd_resp_set_type(req,"application/json");
  httpd_resp_set_hdr(req,"Cache-Control","no-store");
  httpd_resp_set_hdr(req,"X-Content-Type-Options","nosniff");
  return httpd_resp_send(req,body,HTTPD_RESP_USE_STRLEN);
}
static esp_err_t state(httpd_req_t* req) {
  Counters s;
  portENTER_CRITICAL(&lock);
  s=stats; const unsigned count=outbox.size(), lost=outbox.lost(), bad=outbox.rejected();
  portEXIT_CRITICAL(&lock);
  char fingerprint[65]={},ownerId[65]={};
  if(sound(record)){
    uint8_t digest[32];
    if(!verifier(record,fingerprint)||
       mbedtls_sha256_ret(record.ownerPublic,publicBytes,digest,0))
      return reply(req,"503 Service Unavailable","{}");
    hex(digest,sizeof(digest),ownerId);
  }
  char buf[900]={};
  int n=snprintf(buf,sizeof(buf),
    "{\"v\":1,\"owner\":\"%s\",\"nonce\":\"%s\",\"writer_sha\":\"%s\","
    "\"enabled\":%d,\"configured\":%d,\"safe_boot\":%d,\"storage_error\":%d,\"time_ok\":%d,"
    "\"queued\":%u,\"lost\":%u,\"rejected\":%u,\"sent\":%u,\"failed\":%u,\"sampled\":%u,"
    "\"ack\":%u,\"low_memory\":%u,\"stack_left\":%u,\"attempts\":%u,\"http\":%d,\"uptime_ms\":%u}",
    ownerId,challenge,fingerprint,int(enabled.load()),int(record.enabled),int(inhibited),
    int(storageError.load()),int(saneClock(sensorUtc())),count,lost,bad,s.sent,s.failures,s.sampled,
    s.acknowledged,s.lowMemory,s.lowWater,s.attempts,s.status,uint32_t(millis()));
  if(n<=0 || size_t(n)>=sizeof(buf))return reply(req,"503 Service Unavailable","{}");
  return reply(req,"200 OK",buf);
}
static esp_err_t control(httpd_req_t* req) {
  if(!authorized(req))return ESP_OK;
  if(!ready.load()||otaActive||rebootAt||configRecovery)return reply(req,"503 Service Unavailable","{}");
  if(req->method==HTTP_GET){
    Lease op(Changing);
    if(!op)return reply(req,"503 Service Unavailable","{}");
    return state(req);
  }
  char type[48]={};
  if(httpd_req_get_hdr_value_str(req,"Content-Type",type,sizeof(type))!=ESP_OK ||
     strcmp(type,"application/octet-stream")||req->content_len<1 ||req->content_len>464)
    return reply(req,"400 Bad Request","{}");
  char body[465]={};
  if(!receiveExact(req,reinterpret_cast<uint8_t*>(body),req->content_len))return ESP_FAIL;
  char* sep=strchr(body,'\n');
  if(!sep||strlen(body)!=req->content_len)return reply(req,"400 Bad Request","{}");
  if(!authorized(req))return ESP_OK;
  *sep=0;
  Command command={};
  if(!parse(body,command))return reply(req,"400 Bad Request","{}");
  Lease op(Changing);
  if(!op||otaActive||rebootAt||configRecovery||storageError.load())return reply(req,"503 Service Unavailable","{}");
  struct Temporary {
    Record value;
    ~Temporary(){mbedtls_platform_zeroize(&value,sizeof(value));}
  } scratch={record};
  Record& candidate=scratch.value;
  char *sig=sep+1;
  char *key=strchr(sig,'\n');
  if(!candidate.magic){
    // A passwordless LAN is suitable only for local readings. The initial
    // enrollment requires an authenticated admin and a fresh signed command.
    if(command.op!=Operation::Prepare || !key || !currentWebPassword().length())
      return reply(req,"403 Forbidden","{}");
    *key++=0;
    if(strlen(key)!=2*publicBytes || !unhex(key,2*publicBytes,candidate.ownerPublic,publicBytes))
      return reply(req,"400 Bad Request","{}");
  } else if(key){
    return reply(req,"409 Conflict","{}");
  }
  if(!verify(body,challenge,sig,candidate.ownerPublic))return reply(req,"403 Forbidden","{}");
  if(!authorized(req))return ESP_OK;
  if(!candidate.magic && !currentWebPassword().length())return reply(req,"403 Forbidden","{}");
  newNonce();
  if(command.op==Operation::Disable){
    if(!candidate.magic)return state(req);
    candidate.enabled=0;
  } else {
    if(inhibited || WiFi.status()!=WL_CONNECTED)return reply(req,"409 Conflict","{}");
    if(candidate.magic && strcmp(candidate.host,command.host))return reply(req,"409 Conflict","{}");
    if(command.op==Operation::Prepare || command.op==Operation::Rotate){
      if(command.op==Operation::Prepare && candidate.magic)return state(req);
      if(command.op==Operation::Rotate && candidate.enabled)return reply(req,"409 Conflict","{}");
      candidate.magic=recordMagic;
      strcpy(candidate.host,command.host);
      esp_fill_random(candidate.key,sizeof(candidate.key));
    } else {
      if(!sound(candidate)||!saneClock(sensorUtc())||!hasRoom(false))return reply(req,"409 Conflict","{}");
      candidate.enabled=1;
    }
  }
  if(memcmp(&candidate,&record,sizeof(record))){
    bool ok=saveRecord(candidate);
    if(ok)replace(candidate);
    else{enabled.store(false); storageError.store(true);}
    if(!ok)return reply(req,"503 Service Unavailable","{}");
  }
  return state(req);
}
static void registerLocal(httpd_handle_t server){
  httpd_uri_t u={}; u.uri="/api/v1/roomair"; u.method=HTTP_GET; u.handler=control;
  if(httpd_register_uri_handler(server,&u)!=ESP_OK)return;
  u.method=HTTP_POST;
  if(httpd_register_uri_handler(server,&u)!=ESP_OK)httpd_unregister_uri_handler(server,u.uri,HTTP_GET);
}
} // namespace air
