"""Private local installation identity. No signing key, account or token in the project."""
from pathlib import Path
import hashlib, json, os, re, secrets, subprocess, tempfile

from reader_config import location,secure_dir,load,valid_host as host_format,endpoint_digest

def valid_host(value,expected=None,home=None):
    if isinstance(value,str) and value.endswith('.workers.dev'):
        return host_format(value,expected)
    path=(home or location())/'custom-domain.json'
    if not path.exists():raise ValueError('缺少已核实的专用子域名')
    binding=load(path)
    if binding['stage']!='bound' or value!=binding['host'] or expected and binding['name']!=expected:
        raise ValueError('子域名不匹配')
    return host_format(value,binding['name'],endpoint_digest(binding['host']))

def writefile(p,data):
    secure_dir(p.parent)
    with tempfile.NamedTemporaryFile(dir=p.parent,delete=False) as f:
        try:
            f.write(data)
            f.flush(); os.fsync(f.fileno())
            os.replace(f.name,p)
        except BaseException:
            Path(f.name).unlink(missing_ok=True)
            raise

def write(p,doc):
    writefile(p,(json.dumps(doc,separators=(',',':'))+'\n').encode())

def public(home):
    private=home/'owner.pem'
    if private.is_symlink() or not private.is_file() or (os.name!='nt' and
            (private.stat().st_mode & 0o077 or private.stat().st_uid!=os.getuid())):
        raise PermissionError('本机控制密钥缺失或权限异常')
    return subprocess.check_output(['openssl','ec','-in',str(private),'-pubout','-outform','DER'],stderr=subprocess.DEVNULL)

def owner(home):
    doc=load(home/'owner.json')
    if (not re.fullmatch('airg2-[0-9a-f]{12}',doc['worker']) or doc['owner_id']!=hashlib.sha256(public(home)).hexdigest()
        or doc['read']==doc['pair'] or any(not re.fullmatch('[0-9a-f]{64}',doc[k]) for k in ('read','pair'))):
        raise ValueError('本地身份不一致，停止')
    return doc

def initialize(home):
    secure_dir(home)
    private=home/'owner.pem'
    if not (home/'owner.json').exists():
        if not private.exists():
            secret=subprocess.check_output(['openssl','ecparam','-name','prime256v1','-genkey','-noout'])
            with os.fdopen(os.open(private,os.O_CREAT|os.O_EXCL|os.O_WRONLY,0o600),'wb') as f:
                f.write(secret)
        write(home/'owner.json',dict(worker='airg2-'+secrets.token_hex(6),read=secrets.token_hex(32),
             pair=secrets.token_hex(32),owner_id=hashlib.sha256(public(home)).hexdigest()))
    return owner(home)

def digest(s):
    return hashlib.sha256(s.encode('ascii')).hexdigest()

def sign(home,nonce,action):
    if not re.fullmatch('[0-9a-f]{32}',nonce): raise ValueError('无效设备挑战')
    msg=('G2-ROOMAIR-V1\n'+nonce+'\n'+action).encode('ascii')
    signature=subprocess.check_output(['openssl','dgst','-sha256','-sign',str(home/'owner.pem')],input=msg)
    return action.encode('ascii')+b'\n'+signature.hex().encode('ascii')

if __name__=='__main__':
    os.umask(0o077)
    initialize(location())
    print('已就绪，本机私有文件未写入项目。')
