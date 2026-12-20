#pragma once
#include "air_lock.h"
#include "minute_queue.h"
#include <stdio.h>
#include <string.h>
#include <mbedtls/sha256.h>
namespace air {
using namespace g2lab;
constexpr unsigned recordMagic=0x41495232u;
constexpr unsigned maxHost=125;
constexpr unsigned publicBytes=91;
struct Record {
  uint32_t magic;
  char host[maxHost+1];
  uint8_t key[32];
  uint8_t ownerPublic[publicBytes];
  uint8_t enabled;
  uint8_t reserved;
};
static_assert(sizeof(Record)==256,"unexpected persistent config size");
inline bool hexDigit(char c){return (c>='a' && c<='f')||(c>='0' && c<='9');}
inline int nybble(char c){return c>='a'?c-'a'+10:c-'0';}
inline void hex(const uint8_t *bytes,size_t len,char *output) {
  constexpr char symbols[]="0123456789abcdef";
  for(size_t i=0;i<len;++i){
    output[2*i]=symbols[bytes[i]>>4]; output[2*i+1]=symbols[bytes[i]&15];
  }
  output[len*2]=0;
}
inline bool unhex(const char *p,size_t len,uint8_t *out,size_t cap){
  if(len%2 || !len || len/2>cap)return false;
  for(size_t n=0;n<len;n+=2){
    if(!hexDigit(p[n])||!hexDigit(p[n+1]))return false;
    *out++=uint8_t((nybble(p[n])<<4)|nybble(p[n+1]));
  }
  return true;
}
inline bool hostOK(const char *h) {
  // Each installation gets a private Worker label. Only the first signed
  // prepare can select a host; every later operation compares it byte for byte.
  const size_t n=strnlen(h,maxHost+1);
  if(n>maxHost || n<22 || memcmp(h,"airg2-",6) || h[18]!='.')return false;
  for(size_t i=6;i<18;i++)if(!hexDigit(h[i]))return false;
  unsigned dots=0,label=0;
  for(size_t i=19;i<n;i++){
    const char c=h[i];
    if(c=='.'){
      if(!label||h[i-1]=='-')return false;
      label=0;++dots;continue;
    }
    if(!((c>='a'&&c<='z')||(c>='0'&&c<='9')||(label&&c=='-')))return false;
    if(++label>63)return false;
  }
  return dots && label && h[n-1]!='-';
}
inline bool p256Key(const uint8_t *der) {
  // SubjectPublicKeyInfo for an uncompressed P-256 point. mbedTLS validates
  // the public point and verifies proof of possession on enrollment.
  static const uint8_t header[]={
    0x30,0x59,0x30,0x13,0x06,0x07,0x2a,0x86,0x48,0xce,0x3d,0x02,0x01,0x06,
    0x08,0x2a,0x86,0x48,0xce,0x3d,0x03,0x01,0x07,0x03,0x42,0x00,0x04};
  return memcmp(der,header,sizeof(header))==0;
}
inline bool sound(const Record &r) {
  uint8_t nonzero=0;
  for(auto b:r.key)nonzero|=b;
  return nonzero && r.magic==recordMagic && r.enabled<=1 && !r.reserved
      && p256Key(r.ownerPublic) && hostOK(r.host);
}
enum class Operation { Unknown, Prepare, Enable, Disable, Rotate };
struct Command {Operation op; char host[maxHost+1];};
inline bool parse(const char* s,Command& cmd){
  if(!strcmp(s,"off")){cmd.op=Operation::Disable; return true;}
  size_t off=0;
  if(!strncmp(s,"prepare ",8)) {cmd.op=Operation::Prepare;off=8;}
  else if(!strncmp(s,"on ",3)) {cmd.op=Operation::Enable;off=3;}
  else if(!strncmp(s,"rotate ",7)) {cmd.op=Operation::Rotate;off=7;}
  else return false;
  if(!hostOK(s+off))return false;
  memcpy(cmd.host,s+off,strlen(s+off)+1);
  return true;
}
inline bool enough(size_t free,size_t block,bool first) {
  return free >= (first?112u:96u)*1024 && block>=48u*1024;
}
inline bool allowedBoot(bool pressed, bool clean){return clean && !pressed;}
inline bool dueMinute(uint64_t utc,uint32_t last){
  return saneClock(utc) && utc/60>last;
}
}
