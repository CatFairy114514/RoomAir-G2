"""Prepare a pinned, disposable checkout for a build. No network or device operations."""
from pathlib import Path
import hashlib, json, re, os, shutil, subprocess, sys
import certifi

COMMIT='8778fd38aedb47e7e524261c806d0dd0097afdbf'
ROOT=Path(__file__).resolve().parents[1]
repo=Path('upstream').resolve()
src=repo/'DAIKIN/src'
def git(*args):
    return subprocess.check_output(['git','-C',str(repo),*args])
def checked(condition,msg):
    if not condition:raise ValueError(msg)
def once(data,needle,repl):
    checked(data.count(needle)==1, 'unexpected integration point '+needle[:44])
    return data.replace(needle,repl)
checked(git('rev-parse','HEAD').decode().strip()==COMMIT,'revision mismatch')
checked(not git('status','--porcelain'),'use a clean disposable checkout')
checked(not repo.is_relative_to(ROOT.parent),'the build directory must be outside the user project')
roots=Path(certifi.where()).read_bytes()
checked(hashlib.sha256(roots).hexdigest()=='bb92c6ac31c92f4f553bffd6bf093db02c858c23e111b0b4df9bafa3fdbe00d1','expected certifi 2026.11.20')
trust=['GTS Root R4','GTS Root R1','GTS Root R3','ISRG Root X1','ISRG Root X2',
       'SSL.com TLS ECC Root CA 2022','SSL.com TLS RSA Root CA 2022',
       'DigiCert Global Root G2','DigiCert Global Root G3']
pem=''
for name in trust:
    text=roots.decode('utf8').split('# Label: "'+name+'"')
    checked(len(text)==2,'missing root '+name)
    pem+=re.search(r'-----BEGIN CERTIFICATE-----[\s\S]*?-----END CERTIFICATE-----',text[1]).group()+'\n'
main=(src/'main.cpp').read_text()
main=once(main,'static const char *version=DAIKIN_VERSION;', '''#if defined(IOTCLOUD_HUB) || defined(IOTCLOUD_BRY88_SCREEN)
#error "RoomAir is only for G2 full"
#endif
#define ROOMAIR_G2_BUILD 1
#include "air_lock.h"
static const char *version="1.0.0-8778fd-air2.1";''')
main=once(main,'static bool resetConfiguration(){','static bool resetConfiguration(){\n#ifdef ROOMAIR_G2_BUILD\n  if(!air::clearForReset())return false;\n#endif')
main=once(main,'void setup(){','#include "air_runtime.inc"\nvoid setup(){')
main=once(main,'  // Confirm local startup once the command server is available.', '  if(web)air::registerLocal(web);\n  // Confirm local startup once the command server is available.')
main=once(main,'  if(mqttRestart){','  air::poll(millis());\n  if(mqttRestart){')
http=(src/'http.inc').read_text()
needle='  const esp_partition_t *partition=esp_ota_get_next_update_partition(nullptr);'
http=once(http,needle, '''#ifdef ROOMAIR_G2_BUILD
  air::Lease updateLease(air::Updating);
  if(!updateLease)return jsonResponse(req,"503 Service Unavailable","{\\"code\\":\\"busy\\"}");
#endif
'''+needle)
for name in ('air_core.h','air_control.inc','air_lock.h','air_runtime.inc','air_tls.inc','minute_queue.h'):
    shutil.copyfile(ROOT/'firmware'/name,src/name)
(src/'roots.h').write_text('#pragma once\nstatic const char airCa[]=R"CA('+pem+')CA";\n')
(src/'main.cpp').write_text(main)
(src/'http.inc').write_text(http)
with (repo/'DAIKIN/prepare.py').open('a') as output:
    output.write('\n'+(ROOT/'tools/build_paths.py').read_text())
Path('trusted-roots.json').write_text(json.dumps(trust,indent=2))
