// A local, owner-signed switch. The device creates its own write token;
// only the SHA-256 verifier can be read from the LAN. No private key in the image.
static bool verify(const char *action,const char *nonce,const char *signature,
                   const uint8_t *ownerPublic) {
  if(!p256Key(ownerPublic)||strlen(nonce)!=32 || strlen(action)>maxHost+8 || strlen(signature)<16)return false;
  uint8_t der[72],hash[32];
  const size_t count=strnlen(signature,sizeof(der)*2+1);
  if(!unhex(signature,count,der,sizeof(der)))return false;
  char message[maxHost+72];
  int len=snprintf(message,sizeof(message),"G2-ROOMAIR-V1\n%s\n%s",nonce,action);
  if(len<1||size_t(len)>=sizeof(message)||
     mbedtls_sha256_ret(reinterpret_cast<uint8_t*>(message),len,hash,0)!=0)return false;
  mbedtls_pk_context pk;
  mbedtls_pk_init(&pk);
  bool ok=mbedtls_pk_parse_public_key(&pk,ownerPublic,publicBytes)==0 &&
          mbedtls_pk_verify(&pk,MBEDTLS_MD_SHA256,hash,sizeof(hash),der,count/2)==0;
  mbedtls_pk_free(&pk);
  return ok;
}
static bool verifier(const Record &r,char out[65]){
  char token[65]; uint8_t hash[32];
  hex(r.key,32,token);
  int code=mbedtls_sha256_ret(reinterpret_cast<uint8_t*>(token),64,hash,0);
  mbedtls_platform_zeroize(token,sizeof(token));
  if(code)return false;
  hex(hash,sizeof(hash),out);
  return true;
}
