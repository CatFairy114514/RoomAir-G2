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
static int post(const Frame &frame, const Record &r) {
  if(!sound(r)||!r.enabled||!saneClock(sensorUtc())||!prepareTrust())return 0;
  char url[maxHost+32]={}, auth[72]="Bearer ";
  const int n=snprintf(url,sizeof(url),"https://%s/v1/sample",r.host);
  if(n<=0||size_t(n)>=sizeof(url))return 0;
  hex(r.key,32,auth+7);
  uint8_t packet[maxPacket];
  const size_t len=encode(frame,packet);
  esp_http_client_config_t c={};
  c.url=url; c.transport_type=HTTP_TRANSPORT_OVER_SSL;
  c.method=HTTP_METHOD_POST; c.crt_bundle_attach=attachTrust;
  c.skip_cert_common_name_check=false; c.disable_auto_redirect=true;
  c.timeout_ms=12000; c.user_agent="RoomAirG2/1 (ESP32)";
  auto client=esp_http_client_init(&c);
  if(!client){mbedtls_platform_zeroize(auth,sizeof(auth)); return 0;}
  int code=0;
  if(esp_http_client_set_header(client,"Content-Type","application/msgpack")==ESP_OK &&
     esp_http_client_set_header(client,"Authorization",auth)==ESP_OK &&
     esp_http_client_open(client,int(len))==ESP_OK &&
     esp_http_client_write(client,reinterpret_cast<const char*>(packet),int(len))==int(len) &&
     esp_http_client_fetch_headers(client)>=0)
    code=esp_http_client_get_status_code(client);
  esp_http_client_cleanup(client);
  mbedtls_platform_zeroize(auth,sizeof(auth));
  return code;
}
