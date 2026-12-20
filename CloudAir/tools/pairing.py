"""Authenticate one owner and pin one receiving host per G2."""
import re,time
from profile_air import owner,public,load,valid_host,sign,write
from archive import check,Invalid
from relay import request,check_cloud,store_reader

def apply(home,operation,device,cloud=request,check_server=check_cloud):
    cred=owner(home)
    def state(data):
        claimed=data.get('owner')
        check(data.get('v')==1 and (claimed==cred['owner_id'] or
              (claimed=='' and not data.get('writer_sha') and not data.get('configured'))),
              '传感器已绑定其他控制身份')
        check(data['storage_error']==0,'设备存储异常，暂停操作')
        return data
    def action(command=None):
        for attempt in range(17):
            current=device()
            if current is not None:
                state(current)
                if not command:return current
                envelope=sign(home,current['nonce'],command)
                if not current['owner']:
                    check(command.startswith('prepare '),'需先完成首次配对')
                    envelope+=b'\n'+public(home).hex().encode('ascii')
                result=device(envelope)
                if result is not None:
                    check(result.get('owner')==cred['owner_id'],'未能确认绑定')
                    return state(result)
            if attempt!=16:time.sleep(2)
        raise Invalid('设备正在处理请求，未完成操作')
    if operation=='status':return action()
    if operation=='off':
        res=action('off')
        check(res['configured']==0 and res['enabled']==0,'未证实停用')
        return res
    check(operation in ('on','rotate'),'未知操作')
    host=valid_host(load(home/'deployment.json')['host'],cred['worker'])
    cloud_info=check_server(host,cred)
    store_reader(host,cred,cloud_info,home)
    initial=action()
    check(not initial['safe_boot'] and initial['time_ok']==1 and initial['uptime_ms']>=90000,'等待正常启动及校时，异常启动不启用')
    journal=home/'pairing.json'
    base={'owner':cred['owner_id'],'source':cloud_info['source'],'host':host}
    paired=load(journal) if journal.exists() else None
    if paired:
        check(all(paired.get(k)==v for k,v in base.items()),'本地记录与云端来源不一致')
        check(re.fullmatch('[0-9a-f]{64}',paired['writer']),'设备凭据记录异常')
    if operation=='rotate':
        check(paired and cloud_info['paired'],'请先核实已配对记录')
        check(initial['enabled']==0 and initial['configured']==0,'要更换写入凭据，请先显式停用上报')
        previous=paired['writer']
        if not paired.get('rotating'):
            check(initial['writer_sha'] in ('',previous),'请先核实原来的设备凭据')
            write(journal,dict(base,writer=previous,rotating=True))
        # If a prior response was lost, reuse the new device key. The conditional
        # database change accepts a matching retry and rejects a stale owner.
        current=initial
        if current['writer_sha'] in ('',previous):
            current=action('rotate '+host)
        digest=current['writer_sha']
        check(re.fullmatch('[0-9a-f]{64}',digest) and digest!=previous and not current['enabled'],'设备未更换凭据')
        status,_=cloud(host,'/v1/rotate',cred['pair'],(previous+'\n'+digest).encode('ascii'),'text/plain')
        check(status==204,'更换未完成，上报保持停用，可再次尝试')
        write(journal,dict(base,writer=digest))
        return current
    if paired:
        check(not paired.get('rotating') and paired['writer']==initial['writer_sha'],'先核对绑定或完成凭据更换')
    if not initial.get('owner'):
        check(not cloud_info['paired'] and not paired,'云端已有绑定，不能替换')
    pending=action('prepare '+host)
    fingerprint=pending['writer_sha']
    check(re.fullmatch('[0-9a-f]{64}',fingerprint),'缺少设备写入凭据摘要')
    status,_=cloud(host,'/v1/bind',cred['pair'],fingerprint.encode('ascii'),'text/plain')
    check(status==204,'云端拒绝绑定，原有绑定不会覆盖')
    if not paired:write(journal,dict(base,writer=fingerprint))
    res=action('on '+host)
    check(res['configured']==1 and res['enabled']==1 and res['writer_sha']==fingerprint,'未确认运行状态')
    return res
