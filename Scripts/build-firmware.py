#!/usr/bin/env python3
"""Build the BRY88AB151K full application in a temporary checkout. No device access."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import ssl
import subprocess
import sys
import tempfile
from urllib.request import Request, urlopen

UPSTREAM = 'https://github.com/phicomm-io/iotcloud-community-firmware.git'
COMMIT = '8778fd38aedb47e7e524261c806d0dd0097afdbf'
BASE = Path(__file__).resolve().parents[1]
NAME = 'RoomAir-BRY88AB151K.ota.bin.raw'


def run(*args, **options):
    subprocess.run([str(arg) for arg in args], check=True, **options)


def frontend(source, work):
    """Use the immutable release download, or let upstream try its API."""
    lock = json.loads((source / 'frontend.lock.json').read_bytes())
    custom = os.environ.get('PHICOMM_FRONTEND_ARCHIVE')
    if custom:
        archive = Path(custom).expanduser().resolve(strict=True)
        data = archive.read_bytes()
    else:
        import certifi
        url = (f"https://github.com/{lock['repository']}/releases/download/"
               f"{lock['release']}/{lock['asset']}")
        ctx = ssl.create_default_context(cafile=certifi.where())
        try:
            with urlopen(Request(url, headers={'User-Agent': 'RoomAir-G2-build'}),
                         context=ctx, timeout=90) as res:
                data = res.read(32 * 1024 * 1024)
        except OSError:
            print('Release download unavailable, trying the upstream API.', flush=True)
            return
        archive = work / 'frontend.tar.gz'
        archive.write_bytes(data)
    if hashlib.sha256(data).hexdigest() != lock['sha256']:
        raise RuntimeError('Unexpected frontend archive SHA-256')
    # Upstream also verifies the commit, archive entries and checksums.
    os.environ['PHICOMM_FRONTEND_ARCHIVE'] = str(archive)


def verify(data, report):
    if not (report['passed'] and report['stock_ota_compatible']
            and report['firmware_variant'] == 'full' and report['model'] == 'daikin'
            and report['ota_slot_bytes'] == 0x180000 and len(data) <= 0x180000 - 32768
            and hashlib.sha256(data).hexdigest() == report['application_sha256']
            and data[0] == 0xe9 and data[12:14] == b'\0\0' and data[23] == 1
            and data[80:112].rstrip(b'\0') == b'arduino-lib-builder'
            and data[288:320].rstrip(b'\0') == b'BRY88AB151K'
            and data[320:352].rstrip(b'\0') == b'PHICOMM-DAIKIN-1:full'
            and hashlib.sha256(data[:-32]).digest() == data[-32:]
            and b'1.0.0-8778fd-air2.2' in data):
        raise ValueError('G2 image or size validation failed')
    for fragment in (b'/Users/', b'/home/', b'/private/tmp/', b'/tmp/', b'\\Users\\',
                     str(Path.home()).encode() + b'/', str(BASE).encode() + b'/'):
        if fragment in data:
            raise ValueError('An absolute build path is present in this image')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path, default=BASE / 'dist')
    args = parser.parse_args()
    out = args.output.resolve()
    out.mkdir(parents=True, exist_ok=True)
    target = out / NAME
    if target.exists():
        parser.error('Choose an empty output folder')
    import platformio
    if platformio.__version__ != '6.2.0':
        raise RuntimeError('Use the versions from Scripts/firmware-requirements.txt')
    for key in ('PHICOMM_FRONTEND_SOURCE', 'PHICOMM_HUB_FRONTEND_DIST',
                'PLATFORMIO_BUILD_FLAGS', 'PLATFORMIO_BUILD_DIR', 'CPATH', 'LIBRARY_PATH'):
        os.environ.pop(key, None)
    os.environ.update(PHICOMM_FIRMWARE_VARIANT='full', PLATFORMIO_SETTING_ENABLE_TELEMETRY='no',
                      PYTHONDONTWRITEBYTECODE='1')
    with tempfile.TemporaryDirectory(prefix='roomair-') as tmp:
        work = Path(tmp).resolve()
        source = work / 'upstream'
        run('git', '-c', 'advice.detachedHead=false', 'clone', '--depth', '1', '--branch',
            'v1.0.0', UPSTREAM, source)
        revision = subprocess.check_output(['git', '-C', str(source), 'rev-parse', 'HEAD'],
                                           text=True).strip()
        if revision != COMMIT:
            raise RuntimeError('Unexpected firmware source revision')
        frontend(source, work)
        run(sys.executable, BASE / 'CloudAir/tools/overlay.py', cwd=work)
        run(sys.executable, '-m', 'platformio', 'run', '-d', 'DAIKIN', '-e', 'bry88ab',
            '-j', '4', cwd=source)
        report = work / 'budget.json'
        run(sys.executable, 'tools/release/check_esp_budget.py', '--variant', 'full',
            '--layout', 'stock', '--output', report, cwd=source)
        image = source / 'DAIKIN/.pio/build/bry88ab/firmware.bin'
        data = image.read_bytes()
        verify(data, json.loads(report.read_text()))
        run(sys.executable, BASE / 'OTA/daikin_stock_ota.py', image, '--check-only',
            '--sha256', hashlib.sha256(data).hexdigest())
        with target.open('xb') as dst, image.open('rb') as src:
            shutil.copyfileobj(src, dst)
    print(hashlib.sha256(target.read_bytes()).hexdigest(), NAME)


if __name__ == '__main__':
    main()
