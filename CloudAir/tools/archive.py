"""Read-only, incremental RoomAir export. Python 3.9+, no third party packages."""
from contextlib import closing
import argparse, csv, http.client, json, math, os, re, sqlite3, ssl, sys, tempfile, time
from datetime import datetime, timezone
from pathlib import Path
from reader_config import location, load, secure_dir, valid_host,tls_context

CHANNELS=('temperature','humidity','co2','pm25','pm10','tvoc')
LABELS=('温度 °C','相对湿度 %','CO₂ ppm','PM2.5 µg/m³','PM10 µg/m³','TVOC ppb')
LIMITS=((-100,200),(0,100),(0,10000),(0,65535),(0,65535),(0,65535))
FIELDS=('seq','minute','sampled',*CHANNELS,'age_ms')
class Invalid(Exception):pass
def check(v,msg):
    if not v:raise Invalid(msg)

class Client:
    def __init__(self,profile):
        self.host=valid_host(profile['host'],pin=profile.get('host_sha256'))
        self.token=profile['read']
        self.source=profile['source']
        check(re.fullmatch('[a-f0-9]{64}',self.token) and re.fullmatch('[a-f0-9]{32}',self.source),'配置错误')
    def connection(self):
        return http.client.HTTPSConnection(self.host,timeout=15,context=tls_context())
    def fetch(self,path):
        check(re.fullmatch('/v1/(latest|status|history[?]after=[0-9]{1,15})',path),'路径错误')
        for n in range(4):
            try:
                with closing(self.connection()) as c:
                    c.request('GET',path,headers={'Authorization':'Bearer '+self.token,'User-Agent':'RoomAirArchive/1','Accept':'application/json'})
                    r=c.getresponse()
                    if r.status in (429,500,502,503,504) and n<3:
                        time.sleep(62 if r.status==429 else 1<<n);continue
                    check(r.status==200,'接收端响应 HTTP '+str(r.status))
                    check(r.getheader('Content-Type','').split(';')[0]=='application/json','接收端格式错误')
                    raw=r.read(1024*1024+1)
                    check(len(raw)<=1024*1024,'数据过大')
                    payload=json.loads(raw)
                    check(isinstance(payload,dict) and payload.get('source')==self.source,'数据库身份已变化，停止写入')
                    return payload
            except ssl.SSLError:raise
            except (OSError,http.client.HTTPException):
                if n==3:raise
                time.sleep(1<<n)

def validate(row):
    check(isinstance(row,dict) and set(row)==set(FIELDS),'记录字段不完整')
    s=row['sampled'];m=row['minute'];i=row['seq']
    check(type(s) is int and 1704067200<=s<=2147483647 and type(m) is int and s//60==m and type(i) is int and 0<i<10**15,'时间或序号异常')
    ages=json.loads(row['age_ms'])
    check(isinstance(ages,list) and len(ages)==6,'数据年龄异常')
    for name,age,(lo,hi) in zip(CHANNELS,ages,LIMITS):
        value=row[name]
        if value is None:
            check(age is None,'缺测字段不一致')
        else:
            check(type(value) in (float,int) and math.isfinite(value) and lo<=value<=hi,'数值异常')
            check(type(age) is int and 0<=age<3600000,'数据年龄异常')
    return tuple(row[k] for k in FIELDS)

def open_db(file,source):
    check(not file.is_symlink(),'存储位置异常')
    db=sqlite3.connect(file,timeout=12)
    try:
        db.execute('PRAGMA synchronous=FULL')
        with db:
            db.execute('CREATE TABLE IF NOT EXISTS meta(id INTEGER PRIMARY KEY CHECK(id=1),source TEXT NOT NULL,cursor INTEGER NOT NULL)')
            db.execute('INSERT OR IGNORE INTO meta VALUES(1,?,0)',(source,))
            check(db.execute('SELECT source FROM meta WHERE id=1').fetchone()[0]==source,'本地库归属不同，请保留原库')
            db.execute('''CREATE TABLE IF NOT EXISTS samples(seq INTEGER PRIMARY KEY,minute INTEGER NOT NULL UNIQUE,
                sampled INTEGER NOT NULL,temperature REAL,humidity REAL,co2 REAL,pm25 REAL,pm10 REAL,tvoc REAL,age_ms TEXT NOT NULL)''')
        return db
    except BaseException:
        db.close();raise

def cursor(db):
    n=db.execute('SELECT cursor FROM meta WHERE id=1').fetchone()[0]
    check(n==db.execute('SELECT IFNULL(MAX(seq),0) FROM samples').fetchone()[0],'归档游标与记录不符')
    return n

def sync(api,db):
    pages=received=0
    while True:
        with db:
            db.execute('BEGIN')
            start=cursor(db)
        page=api.fetch('/v1/history?after='+str(start))
        check(page.get('source')==api.source,'数据来源不同')
        rows=page['rows']
        check(isinstance(rows,list) and len(rows)<=500 and type(page['next']) is int,'分页错误')
        prev=start
        validated=[]
        for row in rows:
            item=validate(row)
            check(item[0]>prev,'序号倒退')
            prev=item[0]
            validated.append(item)
        check(prev==page['next'],'分页游标不正确')
        if not rows:break
        with db:
            db.execute('BEGIN IMMEDIATE')
            if cursor(db)!=start:continue
            db.executemany('INSERT INTO samples VALUES(?,?,?,?,?,?,?,?,?,?)',validated)
            db.execute('UPDATE meta SET cursor=? WHERE id=1',(prev,))
        pages+=1;received+=len(rows)
        if len(rows)<500:break
    check(db.execute('PRAGMA quick_check').fetchone()==('ok',),'SQLite 完整性异常')
    count,span=db.execute('SELECT count(*),coalesce(max(minute)-min(minute)+1,0) FROM samples').fetchone()
    return {'new':received,'pages':pages,'total':count,'missing':span-count}

def export(db,path):
    if path.exists():raise FileExistsError('请选择新文件，避免覆盖旧导出')
    with tempfile.NamedTemporaryFile(dir=path.parent,mode='w',encoding='utf-8-sig',newline='',delete=False) as out:
        name=Path(out.name)
        try:
            dest=csv.writer(out)
            dest.writerow(('采样时间 UTC','本机时间',*LABELS,*[k+' 数据年龄 ms' for k in CHANNELS],'入库序号'))
            for row in db.execute('SELECT * FROM samples ORDER BY minute'):
                stamp=datetime.fromtimestamp(row[2],timezone.utc)
                dest.writerow([stamp.isoformat(),stamp.astimezone().isoformat(),*row[3:9],*json.loads(row[9]),row[0]])
            out.flush();os.fsync(out.fileno())
        except BaseException:
            out.close();name.unlink(missing_ok=True);raise
    try:os.link(name,path)
    finally:name.unlink(missing_ok=True)

def backup(db,path):
    if path.exists():raise FileExistsError('备份文件已存在')
    with tempfile.NamedTemporaryFile(dir=path.parent,delete=False) as f:temp=Path(f.name)
    try:
        with closing(sqlite3.connect(temp)) as cp:
            db.backup(cp)
            check(cp.execute('PRAGMA integrity_check').fetchone()==('ok',),'备份未通过校验')
            cursor(cp)
        os.link(temp,path)
    finally:temp.unlink(missing_ok=True)

def show(api):
    row=api.fetch('/v1/latest')['row']
    if not row:print('尚无样本');return
    validate(row)
    print('采样于',datetime.fromtimestamp(row['sampled'],timezone.utc).astimezone().isoformat())
    print('距采样约',int(time.time())-row['sampled'],'秒')
    for k,label in zip(CHANNELS,LABELS):
        print(label, '—' if row[k] is None else format(row[k],'.6g'))

def main():
    os.umask(0o077)
    parser=argparse.ArgumentParser(description='RoomAir 私有归档')
    parser.add_argument('action',nargs='?',choices=['latest','sync','csv','backup','collect'],default='sync')
    parser.add_argument('--profile',type=Path,help='可移植只读配置的路径')
    args=parser.parse_args()
    home=secure_dir(location())
    profile=args.profile or home/'reader.json'
    check(profile.is_file(),'云端只读配置尚未就绪。完成接收端授权与核验后才能读取。')
    api=Client(load(profile))
    if args.action=='latest':return show(api)
    folder=secure_dir(home/'Archive'/api.source)
    file=folder/'samples.sqlite'
    if args.action not in ('sync','collect'):check(file.is_file(),'请先同步一次')
    with closing(open_db(file,api.source)) as db:
        if args.action in ('sync','collect'):
            result=sync(api,db)
            print('新增 {new} 条，已有 {total} 条，最早和最晚样本之间缺少 {missing} 分钟。'.format(**result))
            print(file)
        basename=datetime.now().strftime('RoomAir-%Y%m%d-%H%M%S-%f')
        for mode in (('backup','csv') if args.action=='collect' else (args.action,)):
            if mode=='sync':continue
            output=folder/(basename+('.csv' if mode=='csv' else '.sqlite'))
            (export if mode=='csv' else backup)(db,output)
            print(output)
if __name__=='__main__':
    try:main()
    except Invalid as exc:sys.exit(str(exc))
    except (OSError,ValueError,KeyError,TypeError,http.client.HTTPException,sqlite3.Error) as exc:
        sys.exit('未完成。已提交的归档保留，请核对授权、网络与文件路径。错误类型 '+type(exc).__name__)
