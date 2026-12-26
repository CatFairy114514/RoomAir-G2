// Included once inside the air namespace. The sender alone owns this TLS state.
// The pinned Arduino ESP32 SDK omits MBEDTLS_HAVE_TIME_DATE. Keep all
// normal chain and host checks, adding date errors for every chain member.
static bool earlier(const mbedtls_x509_time &a, const mbedtls_x509_time &b) {
  if (a.year != b.year) return a.year < b.year;
  if (a.mon != b.mon) return a.mon < b.mon;
  if (a.day != b.day) return a.day < b.day;
  if (a.hour != b.hour) return a.hour < b.hour;
  if (a.min != b.min) return a.min < b.min;
  return a.sec < b.sec;
}
static int verifyDates(void *, mbedtls_x509_crt *cert, int, uint32_t *flags) {
  const uint64_t seconds = sensorUtc();
  const time_t utc = time_t(seconds);
  struct tm tm = {};
  if (!saneClock(seconds) || !gmtime_r(&utc, &tm)) {
    *flags |= MBEDTLS_X509_BADCERT_OTHER;
    return 0;
  }
  const mbedtls_x509_time current = {tm.tm_year + 1900, tm.tm_mon + 1,
      tm.tm_mday, tm.tm_hour, tm.tm_min, tm.tm_sec};
  if (earlier(current, cert->valid_from)) *flags |= MBEDTLS_X509_BADCERT_FUTURE;
  if (earlier(cert->valid_to, current)) *flags |= MBEDTLS_X509_BADCERT_EXPIRED;
  return 0;
}

// One writer, one immutable CA. Parse before opening the HTTP client so a
// failed allocation cannot leave it running with a partially configured CA.
static mbedtls_x509_crt root;
static bool prepareTrust() {
  static bool ready = false;
  if (ready) return true;
  mbedtls_x509_crt_init(&root);
  if (mbedtls_x509_crt_parse(&root, reinterpret_cast<const uint8_t *>(airCa), sizeof(airCa))) {
    mbedtls_x509_crt_free(&root);
    return false;
  }
  ready = true;
  return true;
}
static esp_err_t attachTrust(void *config) {
  mbedtls_ssl_config *tls = static_cast<mbedtls_ssl_config *>(config);
  mbedtls_ssl_conf_min_version(tls,MBEDTLS_SSL_MAJOR_VERSION_3,MBEDTLS_SSL_MINOR_VERSION_3);
  mbedtls_ssl_conf_authmode(tls, MBEDTLS_SSL_VERIFY_REQUIRED);
  mbedtls_ssl_conf_ca_chain(tls, &root, nullptr);
  mbedtls_ssl_conf_verify(tls, verifyDates, nullptr);
  return ESP_OK;
}
// A session lives only for one bounded burst. No idle connection reserves
// mbedTLS buffers between minutes, and no client survives an owner change.
constexpr unsigned batchLimit=10;
class Session {
  esp_http_client_handle_t client=nullptr;
  bool connected=false,batch=false;
  esp_err_t lastError=ESP_OK;
  uint8_t packet[3+batchLimit*maxPacket];
  static esp_err_t event(esp_http_client_event_t *ev){
    auto *self=static_cast<Session*>(ev->user_data);
    if(ev->event_id==HTTP_EVENT_ON_CONNECTED)self->connected=true;
    if(ev->event_id==HTTP_EVENT_DISCONNECTED || ev->event_id==HTTP_EVENT_ERROR)
      self->connected=false;
    return ESP_OK;
  }
public:
  Session()=default;
  Session(const Session&)=delete;
  Session& operator=(const Session&)=delete;
  ~Session(){if(client)esp_http_client_cleanup(client);}
  bool reusable()const{return connected;}
  bool timeout(uint32_t ms){return client && esp_http_client_set_timeout_ms(client,int(ms))==ESP_OK;}
  bool connectionFailed()const{return lastError==ESP_ERR_HTTP_CONNECT;}
  bool replyFailed()const{
    return lastError==ESP_ERR_HTTP_FETCH_HEADER || lastError==ESP_ERR_HTTP_CONNECTION_CLOSED;
  }
  bool begin(const Record &r,bool useBatch=false){
    if(client||!sound(r)||!r.enabled||!saneClock(sensorUtc())||!prepareTrust())return false;
    batch=useBatch;
    char url[maxHost+32]={},auth[72]="Bearer ";
    const int n=snprintf(url,sizeof(url),batch?"https://%s/v1/batch":"https://%s/v1/sample",r.host);
    if(n<=0||size_t(n)>=sizeof(url))return false;
    esp_http_client_config_t c={};
    c.url=url; c.transport_type=HTTP_TRANSPORT_OVER_SSL;
    c.method=HTTP_METHOD_POST; c.crt_bundle_attach=attachTrust;
    c.skip_cert_common_name_check=false; c.disable_auto_redirect=true;
    c.timeout_ms=24000; c.user_agent="RoomAirG2/1 (ESP32)";
    c.user_data=this; c.event_handler=event;
    client=esp_http_client_init(&c);
    if(!client)return false;
    hex(r.key,32,auth+7);
    const bool ok=esp_http_client_set_header(client,"Content-Type","application/msgpack")==ESP_OK &&
                  esp_http_client_set_header(client,"Authorization",auth)==ESP_OK;
    mbedtls_platform_zeroize(auth,sizeof(auth));
    return ok;
  }
  int send(const Frame &f){return send(&f,1);}
  int send(const Frame *frames,unsigned count){
    if(!client||!saneClock(sensorUtc())||!frames||!count||count>batchLimit||(!batch&&count!=1))return 0;
    int length=0;
    if(batch){
      packet[length++]=0x92;
      packet[length++]=2;
      packet[length++]=uint8_t(0x90+count);
    }
    uint8_t one[maxPacket];
    for(unsigned i=0;i<count;++i){
      const size_t size=encode(frames[i],one);
      memcpy(packet+length,one,size);
      length+=int(size);
    }
    if(esp_http_client_set_post_field(client,reinterpret_cast<const char*>(packet),length)!=ESP_OK)
      return 0;
    const esp_err_t err=esp_http_client_perform(client);
    lastError=err;
    // IDF 4.4.7 returns MAX_REDIRECT for *all* non-2xx responses when
    // redirection is disabled. Never accept a previous 204 on I/O error.
    const int status=esp_http_client_get_status_code(client);
    if(err==ESP_OK || (err==ESP_ERR_HTTP_MAX_REDIRECT && status>=300 && status<600))
      return status;
    return 0;
  }
};
inline int post(const Frame &f,const Record &r){
  Session session;
  return session.begin(r)?session.send(f):0;
}
