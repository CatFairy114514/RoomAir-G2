#!/usr/bin/env python3
"""Set up optional minute history for one G2 that is already connected to the Mac."""
import argparse
import base64
import getpass
import hashlib
import http.client
import ipaddress
import json
import os
import plistlib
import re
import subprocess
import sys
from contextlib import closing

import deployment
import pairing
from archive import Invalid, check
from profile_air import initialize, load, location, owner, secure_dir, valid_host, write
from reader_config import endpoint_digest, valid_host as host_format
from relay import check_cloud, store_reader


def mac_binding():
    raw = subprocess.check_output(
        ['/usr/bin/defaults', 'export', 'local.roomair.g2', '-'], stderr=subprocess.DEVNULL)
    saved = plistlib.loads(raw)['RoomAir.localDevice']
    address = ipaddress.IPv4Address(saved['host'])
    check(any(address in ipaddress.ip_network(block) for block in
              ('10.0.0.0/8', '172.16.0.0/12', '192.168.0.0/16')), '请先在 Mac 应用里绑定局域网设备')
    device = saved['id'].lower()
    check(re.fullmatch(r'[0-9a-f]{12}', device), '设备编号格式无效')
    return str(address), device


def local(address, route, secret=None, body=None):
    headers = {'Accept': 'application/msgpack' if route == 'info' else 'application/json'}
    if secret:
        headers['Authorization'] = 'Basic ' + base64.b64encode(
            ('admin:' + secret).encode('utf-8')).decode('ascii')
    if body is not None:
        headers['Content-Type'] = 'application/octet-stream'
    with closing(http.client.HTTPConnection(address, 80, timeout=8)) as connection:
        connection.request('POST' if body is not None else 'GET', '/api/v1/' + route, body, headers)
        res = connection.getresponse()
        data = res.read(65537)
        if res.status == 503 and route == 'roomair':
            return None
        check(res.status not in (401, 403), '请核对管理密码和本机控制身份')
        check(res.status == 200 and len(data) <= 65536, '设备未接受请求，HTTP ' + str(res.status))
        if route == 'info':
            import msgpack
            result = msgpack.unpackb(data, raw=False)
            check(result.get('code') == 'ok', '设备信息无效')
            return result['data']
        return json.loads(data)


def identity_link(reader, device):
    stamp = 'RoomAir-Mac-v1\n' + reader['source'] + '\n' + device
    return dict(source=reader['source'], host_sha256=endpoint_digest(reader['host']),
                device_sha256=hashlib.sha256(stamp.encode('ascii')).hexdigest())


def configure_device(home, operation):
    address, device = mac_binding()
    info = local(address, 'info')
    check(info.get('model') == 'daikin' and info.get('device_id', '').lower() == device
          and info.get('hardware_model') in ('BRY88AB151K', 'BRY88AX151K')
          and info.get('firmware_variant') == 'full'
          and info.get('version') in ('1.0.0-8778fd-air2.1', '1.0.0-8778fd-air2.2'),
          '局域网的设备与 Mac 绑定的 G2 或目标固件不一致')
    check(info.get('auth_required') is True, '设置设备管理密码并在 Mac 重新连接后，才能配置云端')
    cred = owner(home)
    link = home / 'reader-device.json'
    if link.exists():
        check(identity_link(load(home / 'reader.json'), device) == load(link),
              'Mac 已绑定其他云端来源或设备，请核对原配置')
    check(sys.stdin.isatty(), '请在终端交互输入密码')
    secret = getpass.getpass('设备管理密码（只在可信局域网使用） ')
    check(secret and len(secret.encode('utf-8')) <= 32, '设备密码长度无效')

    def talk(body=None):
        return local(address, 'roomair', secret, body)

    first = pairing.apply(home, 'status', talk)
    if operation in ('off', 'rotate'):
        check(not first['queued'], '设备仍在补发。请等队列清空后再停用或更换凭据。')
    if operation == 'status':
        result = first
    else:
        result = pairing.apply(home, operation, talk)
    if operation == 'on':
        reader = load(home / 'reader.json')
        check(result['owner'] == cred['owner_id'] and reader['read'] == cred['read']
              and load(home / 'pairing.json')['source'] == reader['source'], '云端来源未通过核对')
        binding = identity_link(reader, device)
        if link.exists():
            check(binding == load(link), '保留原有绑定，请先核对设备')
        else:
            write(link, binding)
        print('设备已开启上报。回到「室内空气」的设置页，点击「检查配置」或「立即同步」。')
    print('上报', '开' if result['enabled'] else '关', ' 待发', result['queued'],
          ' 已确认', result['sent'], ' 挤出', result['lost'], ' 拒收', result['rejected'])


def use_custom_domain(home, name):
    # Add the Worker custom domain in the Cloudflare dashboard before this step.
    # No DNS or zone permissions are required by this utility.
    cred = owner(home)
    check(not (home / 'pairing.json').exists(), '已配对，禁止切换站点')
    state = load(home / 'deployment.json')
    check(state['name'] == cred['worker'] and state['host'].endswith('.workers.dev'),
          '仅可为首次安装选择已配置好的专用子域名')
    host = host_format(name, cred['worker'], endpoint_digest(name))
    check(not host.endswith('.workers.dev'), '请填写新建的专用子域名')
    previous = state['host']
    pin = home / 'custom-domain.json'
    record = dict(host=host, name=cred['worker'], previous=previous, stage='bound')
    check(not pin.exists() or load(pin) == record, '已有其他站点记录')
    created = not pin.exists()
    if created:
        write(pin, record)
    try:
        result = check_cloud(valid_host(host, cred['worker'], home), cred)
        check(not result['paired'], '此 Worker 已绑定设备')
        store_reader(host, cred, result, home, migrate=True)
    except Exception:
        # A mistyped custom domain must not lock a new installation to that name.
        if created and load(pin) == record:
            pin.unlink()
        raise
    write(home / 'deployment.json', dict(state, host=host))
    print('已核对专用子域名和云端来源。')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='operation', required=True)
    sub.add_parser('login', help='登录自己的 Cloudflare 账户')
    sub.add_parser('deploy', help='在该账户新建独立 Worker 和 D1')
    sub.add_parser('domain', help='在首次配对前选择已绑定的专用子域名').add_argument('host')
    for action, hint in [('status', '查看传感器队列'), ('on', '配对并开启上报'),
                         ('off', '停用上报'), ('rotate', '停用后更新写入凭据')]:
        sub.add_parser(action, help=hint)
    args = parser.parse_args()
    os.umask(0o077)
    home = secure_dir(location())
    if args.operation == 'login':
        folder = deployment.cache()
        deployment.prepare(folder)
        env = {**os.environ, 'WRANGLER_SEND_METRICS': 'false', 'CLOUDFLARE_AUTH_USE_KEYRING': 'true'}
        subprocess.run([str(folder / 'node_modules/.bin/wrangler'), 'login'], cwd=folder,
                       check=True, env=env)
    elif args.operation == 'deploy':
        cred = initialize(home)
        print('本次使用的 Worker 和 D1 名称为', cred['worker'])
        deployment.deploy(deployment.cache())
    elif args.operation == 'domain':
        use_custom_domain(home, args.host.lower())
    else:
        configure_device(home, args.operation)


if __name__ == '__main__':
    try:
        main()
    except Invalid as error:
        sys.exit(str(error))
    except ModuleNotFoundError:
        sys.exit('请先安装 msgpack 依赖，见云端设置说明。')
    except (KeyError, ValueError, TypeError, OSError, subprocess.SubprocessError,
            http.client.HTTPException, plistlib.InvalidFileException) as error:
        sys.exit('操作未完成。请检查工具版本、设备连接及本机配置。' + type(error).__name__)
