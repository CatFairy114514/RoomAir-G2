"""Cloud commissioning protocol, with no firmware transport."""
import http.client,json,time,ssl,re,os
from contextlib import closing
from profile_air import valid_host,owner,write,load,location
from reader_config import tls_context,endpoint_digest
from archive import check, Invalid

def request(host,path,secret,body=None,content='application/msgpack',factory=None):
    valid_host(host)
    check(path in ('/v1/status','/v1/check','/v1/bind','/v1/rotate','/v1/latest','/v1/sample','/v1/history?after=0'),'接口无效')
    if factory is None:
        factory=lambda:http.client.HTTPSConnection(host,timeout=12,context=tls_context())
    with closing(factory()) as c:
        headers={'User-Agent':'RoomAirG2/1 (ESP32)','Accept':'application/json'}
        if secret:headers['Authorization']='Bearer '+secret
        if body is not None:headers['Content-Type']=content
        c.request('POST' if body is not None else 'GET',path,body,headers)
        r=c.getresponse()
        data=r.read(256*1024+1)
        check(len(data)<=256*1024,'接收端响应过大')
        return r.status,data

def repeat_probe(fn,attempts=3):
    # Retry reads only. Do not repeat a device binding or key change.
    for n in range(attempts):
        try:return fn()
        except ssl.SSLCertVerificationError:raise
        except (OSError,http.client.HTTPException):
            if n+1==attempts:raise
            time.sleep(2**n)

def check_cloud(host,creds,factory=None):
    valid_host(host,creds['worker'])
    def call(*args):return repeat_probe(lambda:request(host,*args,factory=factory))
    check(call('/v1/status',None)[0]==401,'匿名读取没有被拒绝')
    check(call('/v1/history?after=0',creds['pair'])[0]==401,'读写权限没有隔离')
    code,raw=call('/v1/status',creds['read'])
    check(code==200,'云端身份未验证')
    result=json.loads(raw)
    check(result.get('v')==1 and re.fullmatch('[0-9a-f]{32}',result.get('source','')) and abs(result['utc']-time.time())<110,'云端版本或时钟无效')
    code,raw=call('/v1/latest',creds['read'])
    check(code==200 and json.loads(raw)['source']==result['source'],'接收端读取失败')
    if not result['paired']:check(json.loads(raw)['row'] is None,'未配对新库已有数据，请核实')
    return result

def reader_config(host,creds,result):
    reader={'host':valid_host(host,creds['worker']),'read':creds['read'],'source':result['source']}
    reader['host_sha256']=endpoint_digest(host)
    return reader

def store_reader(host,creds,result,home,migrate=False):
    p=home/'reader.json'
    reader=reader_config(host,creds,result)
    previous=load(p) if p.exists() else None
    if previous and reader!=previous:
        check(migrate and not result['paired'] and not (home/'pairing.json').exists(),'本地已有不同的只读配置，已停止')
        binding=load(home/'custom-domain.json')
        check(binding['stage']=='bound' and binding['host']==host and binding['previous']==previous['host']
             and previous['source']==reader['source'] and previous['read']==reader['read'],'无法确认同一数据库')
    if previous!=reader:write(p,reader)
    return reader
