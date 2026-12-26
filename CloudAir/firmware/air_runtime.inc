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
  uint32_t hold=0,lowTotal=0,lowBlock=0,allocFailed=0;
  uint32_t before=0,blockBefore=0,after=0,blockAfter=0;
  uint32_t splitChecks=0,splitSent=0,reused=0,transport=0;
  uint32_t connectErrors=0,replyErrors=0,lastElapsed=0;
  uint32_t requests=0,batchRequests=0,batchRows=0,fallbacks=0;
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
constexpr uint32_t heapFlags=MALLOC_CAP_INTERNAL|MALLOC_CAP_8BIT;
struct Memory {
  uint32_t freeBytes,block;
  static Memory read(){
    return {uint32_t(heap_caps_get_free_size(heapFlags)),
            uint32_t(heap_caps_get_largest_free_block(heapFlags))};
  }
};
static bool hasRoom(bool first) {
  const Memory m=Memory::read();
  return enough(m.freeBytes,m.block,first);
}
enum class Hold : uint32_t { None, Total, Contiguous, Allocation, Task, Trust };
static void noteMemory(Memory m,Hold cause) {
  portENTER_CRITICAL(&lock);
  ++stats.lowMemory;
  if(cause==Hold::Total)++stats.lowTotal;
  if(cause==Hold::Contiguous)++stats.lowBlock;
  if(cause==Hold::Allocation||cause==Hold::Task||cause==Hold::Trust)++stats.allocFailed;
  stats.hold=uint32_t(cause);stats.before=m.freeBytes;stats.blockBefore=m.block;
  portEXIT_CRITICAL(&lock);
}
// Use the 8-bit internal heap for both checks. ESP.getFreeHeap() also
// includes instruction-only memory. Keep the existing 96 KiB total floor.
// On fragmented heaps, probe both TLS buffers and extra working memory
// simultaneously, then release the allocations before the handshake.
// This is only a preflight. All transport errors still retain the frame.
static Hold admission(Memory m,bool &split) {
  split=false;
  if(m.freeBytes<96u*1024)return Hold::Total;
  if(enough(m.freeBytes,m.block,false))return Hold::None;
  static_assert(CONFIG_MBEDTLS_SSL_MAX_CONTENT_LEN==16384,"review TLS memory budget");
  constexpr size_t buffer=CONFIG_MBEDTLS_SSL_MAX_CONTENT_LEN+2048;
  if(m.block<buffer)return Hold::Contiguous;
  void *rx=heap_caps_malloc(buffer,heapFlags);
  void *tx=rx?heap_caps_malloc(buffer,heapFlags):nullptr;
  void *extra=tx?heap_caps_malloc(8192,heapFlags):nullptr;
  // 44 KiB reserved above. Leave 50 KiB free, including 2 KiB of
  // tolerance for allocator overhead and concurrent sampling at the floor.
  split=extra && heap_caps_get_free_size(heapFlags)>=50u*1024;
  if(extra)heap_caps_free(extra);
  if(tx)heap_caps_free(tx);
  if(rx)heap_caps_free(rx);
  return split?Hold::None:Hold::Allocation;
}
static bool canSend(){
  return enabled.load()&&!paused.load()&&!otaActive&&!rebootAt&&
         WiFi.status()==WL_CONNECTED&&saneClock(sensorUtc());
}
// The sensor task only shares short queue/counter copies with the uploader.
// No network, allocation or formatting work runs inside the critical section.
static unsigned service(Retry &retry){
  if(!canSend())return 1;
  Lease lease(Sending);
  if(!lease||!canSend())return 1;
  // Only this sender uses these counters. They expire by progress, including
  // across millis() wrap. The original /sample always handles a lone frame.
  static unsigned singles=0,serverErrors=0;
  Frame frames[batchLimit];
  portENTER_CRITICAL(&lock);
  unsigned count=outbox.peekBatch(frames,singles?1:batchLimit);
  portEXIT_CRITICAL(&lock);
  if(!count)return 1;
  const bool batch=count>1;
  Memory m=Memory::read();
  if(m.freeBytes<96u*1024){noteMemory(m,Hold::Total);return 10;}
  if(m.block<18u*1024){noteMemory(m,Hold::Contiguous);return 10;}
  if(!prepareTrust()){noteMemory(m,Hold::Trust);return 10;}
  m=Memory::read(); // Account for the one-time CA allocation.
  bool split=false;
  const Hold cause=admission(m,split);
  if(cause!=Hold::None){noteMemory(m,cause);return 10;}
  uint32_t firstAck=0;
  portENTER_CRITICAL(&lock);
  stats.hold=0;stats.before=m.freeBytes;stats.blockBefore=m.block;
  if(split)++stats.splitChecks;
  portEXIT_CRITICAL(&lock);
  unsigned wait=1;
  {
    Session session;
    const bool initialized=session.begin(record,batch);
    for(unsigned i=0;i<4;++i){
      if(!canSend())break;
      // A slow first TLS handshake must not consume the entire reuse window.
      // Limit additional requests to the same 8 s reuse window.
      const uint32_t started=millis();
      if(i){
        const uint32_t elapsed=started-firstAck;
        if(!session.reusable() || elapsed>=7500u || !session.timeout(8000u-elapsed))break;
      }
      const int code=initialized?session.send(frames,count):0;
      const uint32_t finished=millis();
      if(!i && code==204)firstAck=finished;
      const uint32_t watermark=uxTaskGetStackHighWaterMark(nullptr);
      wait=retry.delaySeconds(code);
      portENTER_CRITICAL(&lock);
      ++stats.requests;
      if(batch)++stats.batchRequests;
      stats.status=code; stats.lowWater=watermark;
      stats.lastElapsed=finished-started;
      if(code==204){
        // A 204 confirms the exact contents of every submitted minute.
        // Check each FIFO timestamp even if sampling overtook us in flight.
        for(unsigned j=0;j<count;++j)outbox.settle(frames[j].utc,204);
        stats.sent+=count;stats.acknowledged=frames[count-1].utc;
        if(batch)stats.batchRows+=count;
        if(split)stats.splitSent+=count;
        if(i)stats.reused+=count;
        serverErrors=0;
        if(singles)--singles;
        count=outbox.peekBatch(frames,batch?batchLimit:1);
      }else{
        ++stats.failures;
        if(code==0){
          ++stats.transport;
          if(session.connectionFailed())++stats.connectErrors;
          if(session.replyFailed())++stats.replyErrors;
        }
        if(!batch){
          if(outbox.settle(frames[0].utc,code)&&singles)--singles;
        }else{
          // Never discard a batch on *any* error. If the route was rolled
          // back or one row is invalid, isolate via the original endpoint.
          const bool missing=code==404||code==405;
          const bool isolate=code==400||code==409||code==413||code==415||code==422;
          if(missing||isolate||(code>=500&&code<600&&++serverErrors>=3)){
            singles=missing?capacity:count;
            ++stats.fallbacks;serverErrors=0;wait=2;
          }
        }
        // Keep the original authorization and rate-limit backoffs. A slow
        // transport must still get multiple opportunities per sample period.
        if((code==0||(code>=500&&code<600))&&outbox.size()>1&&wait>15)wait=15;
        count=0;
      }
      // Legacy readers expect confirmed rows plus unsuccessful attempts.
      stats.attempts=stats.sent+stats.failures;
      portEXIT_CRITICAL(&lock);
      if(!count)break;
    }
  }
  const Memory after=Memory::read();
  portENTER_CRITICAL(&lock);
  stats.after=after.freeBytes;stats.blockAfter=after.block;
  portEXIT_CRITICAL(&lock);
  return wait;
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
    const Memory m=Memory::read();
    // The task needs a 12 KiB stack. Its first send checks memory again
    // after both the task and the CA chain have actually been allocated.
    if(m.freeBytes<112u*1024 || m.block<20u*1024){
      noteMemory(m,m.freeBytes<112u*1024?Hold::Total:Hold::Contiguous);
      return;
    }
    taskCreated=xTaskCreate(uploader,"air-send",12288,nullptr,1,nullptr)==pdPASS;
    if(!taskCreated)noteMemory(m,Hold::Task);
  }
}
static esp_err_t reply(httpd_req_t* req,const char* status,const char* body) {
  httpd_resp_set_status(req,status); httpd_resp_set_type(req,"application/json");
  httpd_resp_set_hdr(req,"Cache-Control","no-store");
  httpd_resp_set_hdr(req,"X-Content-Type-Options","nosniff");
  return httpd_resp_send(req,body,HTTPD_RESP_USE_STRLEN);
}
// This GET can run during a send. Never touch Record, challenge or key data.
static esp_err_t health(httpd_req_t *req){
  Counters s;
  portENTER_CRITICAL(&lock);
  s=stats;const unsigned count=outbox.size(),lost=outbox.lost(),bad=outbox.rejected();
  portEXIT_CRITICAL(&lock);
  const Memory m=Memory::read();
  char buf[1024];
  const int n=snprintf(buf,sizeof(buf),
    "{\"v\":1,\"enabled\":%d,\"safe_boot\":%d,\"storage_error\":%d,\"time_ok\":%d,"
    "\"queued\":%u,\"lost\":%u,\"rejected\":%u,\"sent\":%u,\"failed\":%u,\"sampled\":%u,"
    "\"ack\":%u,\"low_memory\":%u,\"stack_left\":%u,\"attempts\":%u,\"http\":%d,\"uptime_ms\":%u,"
    "\"free\":%u,\"block\":%u,\"hold\":%u,\"low_total\":%u,\"low_block\":%u,\"alloc_failed\":%u,"
    "\"free_before\":%u,\"block_before\":%u,\"free_after\":%u,\"block_after\":%u,"
    "\"connect_errors\":%u,\"reply_errors\":%u,\"elapsed_ms\":%u,"
    "\"requests\":%u,\"batch_requests\":%u,\"batch_rows\":%u,\"fallbacks\":%u,"
    "\"split_checks\":%u,\"split_sent\":%u,\"reused\":%u,\"transport\":%u,\"sending\":%d}",
    int(enabled.load()),int(inhibited),int(storageError.load()),int(saneClock(sensorUtc())),
    count,lost,bad,s.sent,s.failures,s.sampled,s.acknowledged,s.lowMemory,s.lowWater,
    s.attempts,s.status,uint32_t(millis()),m.freeBytes,m.block,s.hold,s.lowTotal,s.lowBlock,
    s.allocFailed,s.before,s.blockBefore,s.after,s.blockAfter,s.connectErrors,s.replyErrors,s.lastElapsed,
    s.requests,s.batchRequests,s.batchRows,s.fallbacks,
    s.splitChecks,s.splitSent,
    s.reused,s.transport,int(active.load()==Sending));
  if(n<=0||size_t(n)>=sizeof(buf))return reply(req,"503 Service Unavailable","{}");
  return reply(req,"200 OK",buf);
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
    if(!strcmp(req->uri,"/api/v1/roomair?health=1"))return health(req);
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
