"""Deploy a private Worker and D1 on the selected account, without embedding credentials."""
from pathlib import Path
import sys,os,tempfile,json,subprocess,shutil,re,time
from profile_air import owner,location,load,write,digest,valid_host,secure_dir
from relay import check_cloud,store_reader
from archive import check,Invalid
HERE=Path(__file__).resolve().parents[1]
def cache():
    if os.environ.get('ROOMAIR_TOOL_CACHE'):return Path(os.environ['ROOMAIR_TOOL_CACHE']).expanduser().resolve()
    return Path.home()/'Library/Caches/RoomAirCloud/wrangler-4.176.0'
def runtime():
    check(shutil.which('node') and shutil.which('npm'),'需要 Node.js 24 和 npm')
    version=subprocess.check_output(['node','--version'],text=True).strip()
    check(version.startswith('v24.'),'请使用 Node.js 24 LTS')
def config(label,db):
    return {'name':label,'main':'worker.mjs','compatibility_date':'2026-03-01',
        'workers_dev':True,'preview_urls':False,'observability':{'enabled':False},
        'ratelimits':[{'name':'AIR_RATE','namespace_id':str(100000000+int(label[-7:],16)),
           'simple':{'limit':240,'period':60}}],
        'd1_databases':[{'binding':'DB','database_name':label,'database_id':db}]}
def bindings(doc):
    return {'PAIR_SHA':digest(doc['pair']),'READ_SHA':digest(doc['read'])}
def wrangler(path,*args,structured=False,missing_ok=False):
    cmd=[str(path/'node_modules/.bin/wrangler'),*args]
    env={**os.environ,'WRANGLER_SEND_METRICS':'false','WRANGLER_HIDE_BANNER':'true','CI':'true','NO_COLOR':'1'}
    if sys.platform=='darwin':env['CLOUDFLARE_AUTH_USE_KEYRING']='true'
    p=subprocess.run(cmd,cwd=path,env=env,stdin=subprocess.DEVNULL,capture_output=True,text=True,timeout=180)
    if p.returncode:
        if args[0]=='whoami' and re.search(r'"loggedIn"\s*:\s*false',p.stderr+p.stdout):
            return {'loggedIn':False}
        code=re.search(r'(?:\[code:|["\x27]code["\x27]:)\s*(\d+)',p.stderr+p.stdout)
        if missing_ok and code and code[1] in ('10007','10090'):return None
        raise Invalid('Wrangler '+args[0]+' 失败。'+('Cloudflare 错误 '+code[1] if code else '请检查连接、账户授权和资源名称。'))
    return json.loads(p.stdout) if structured else p.stdout
def prepare(path):
    runtime()
    secure_dir(path)
    check(not any((path/f).exists() for f in ('.env','.dev.vars','wrangler.toml','wrangler.json')),'请使用项目专属缓存目录')
    for f in ('worker.mjs','schema.sql','package.json','package-lock.json'):
        check(not (path/f).is_symlink(),'缓存中存在异常链接')
        if (HERE/'cloud'/f).resolve()!=(path/f).resolve():shutil.copyfile(HERE/'cloud'/f,path/f)
    if not (path/'node_modules/.bin/wrangler').is_file():
        npm=['npm']
        subprocess.run([*npm,'ci','--ignore-scripts','--no-fund','--no-audit'],cwd=path,check=True)
    check('4.176.0' in wrangler(path,'--version'),'部署工具版本不符')
def deploy(path):
    prepare(path)
    home=secure_dir(location())
    cred=owner(home); label=cred['worker']
    who=wrangler(path,'whoami','--json',structured=True)
    check(who.get('loggedIn'),'需要用户在 Cloudflare 完成官方授权。')
    ids=[v['id'] for v in who['accounts']]
    account=os.environ.get('CLOUDFLARE_ACCOUNT_ID') or (ids[0] if len(ids)==1 else '')
    check(account in ids and re.fullmatch(r'[a-f0-9]{32}',account),'需要确定唯一的目标账户')
    os.environ['CLOUDFLARE_ACCOUNT_ID']=account
    statepath=home/'deployment.json'
    state=load(statepath) if statepath.exists() else {'account':account,'name':label}
    check(state.get('account')==account and state.get('name')==label,'目标账户与项目不同')
    if not state.get('host'):
        versions=wrangler(path,'versions','list','--name',label,'--json',structured=True,missing_ok=True)
        check(versions is None,'同名服务已存在，请先核对归属，不覆盖')
    # The first provisioning records the resource identity before creation.
    def lookup():
        dbs=wrangler(path,'d1','list','--json',structured=True)
        return next((d['uuid'] for d in dbs if d['name']==label),None)
    found=lookup()
    if found is not None:
        check(statepath.exists() and state.get('db',found)==found,'同名资源没有本地归属记录')
    else:
        check('db' not in state,'已记录的数据库不存在，禁止重建覆盖')
        write(statepath,state)
        wrangler(path,'d1','create',label,'--update-config=false')
        found=lookup()
    check(found and re.fullmatch('[a-fA-F0-9-]{36}',found),'数据库身份未知')
    state['db']=found;write(statepath,state)
    write(path/'wrangler.jsonc',config(label,found))
    if 'host' not in state:
        wrangler(path,'d1','execute','DB','--remote','--file','schema.sql','--yes')
        with tempfile.TemporaryDirectory(prefix='g2-deploy-') as td:
            secret=Path(td)/'verifiers.json'
            write(secret,bindings(cred))
            out=wrangler(path,'deploy','--secrets-file',str(secret))
        hosts=re.findall(r'https://('+re.escape(label)+r'\.[a-z0-9-]+\.workers\.dev)\b',out)
        check(len(set(hosts))==1,'需要在 Cloudflare 核对 workers.dev 地址')
        state['host']=valid_host(hosts[0],label);write(statepath,state)
    host=valid_host(state['host'],label)
    for i in range(6):
        try:
            info=check_cloud(host,cred)
            store_reader(host,cred,info,home)
            break
        except (OSError,Invalid):
            if i==5:raise
            time.sleep(2**i)
    print('已验证受保护接收端、数据库及只读入口。未改动传感器。')
