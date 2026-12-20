"""Read-only client configuration. Uses only the Python standard library."""
from pathlib import Path
import json,os,re,sys,ssl,hashlib

def tls_context():
    ctx=ssl.create_default_context()
    # The python.org macOS package can have an empty default store until
    # its post-install helper runs. Use Apple's public CA list in this process.
    # Do not change global trust, hostname checks or the user's Python install.
    if sys.platform=='darwin' and ctx.cert_store_stats()['x509_ca']==0:
        ctx.load_verify_locations(cafile='/etc/ssl/cert.pem')
    ctx.minimum_version=ssl.TLSVersion.TLSv1_2
    return ctx

def location():
    if os.environ.get('ROOMAIR_HOME'):
        return Path(os.environ['ROOMAIR_HOME']).expanduser().resolve()
    if sys.platform == 'darwin':
        return Path.home()/'Library'/'Application Support'/'RoomAirCloud'
    if sys.platform == 'win32':
        return Path(os.environ['LOCALAPPDATA'])/'RoomAirCloud'
    return Path.home()/'.local'/'share'/'RoomAirCloud'

def secure_dir(p):
    if p.is_symlink(): raise ValueError("不能用符号链接作为凭据目录")
    p.mkdir(parents=True,mode=0o700,exist_ok=True)
    if os.name!='nt' and ((p.stat().st_mode & 0o077) or p.stat().st_uid!=os.getuid()):
        raise PermissionError("私有目录权限不符，请检查 RoomAirCloud")
    return p

def load(p):
    if p.is_symlink() or not p.is_file() or (os.name!='nt' and (p.stat().st_mode & 0o077 or p.stat().st_uid!=os.getuid())):
        raise PermissionError('缺少私有配置或权限不安全')
    return json.loads(p.read_bytes())

def endpoint_digest(host):
    return hashlib.sha256(host.encode('ascii')).hexdigest()

def valid_host(value, expected=None, pin=None):
    if not isinstance(value,str) or len(value)>125 or not re.fullmatch(
            r'airg2-[0-9a-f]{12}(?:\.[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?){2,}',value):
        raise ValueError("请核对接收端主机名")
    if pin is not None or not re.fullmatch(r'airg2-[0-9a-f]{12}\.[a-z0-9-]+\.workers\.dev',value):
        if not pin or pin!=endpoint_digest(value):raise ValueError('接收端与记录不一致')
    if expected and value.split('.')[0]!=expected: raise ValueError('服务名与本机记录不一致')
    return value
