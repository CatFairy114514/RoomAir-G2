#!/usr/bin/env python3
"""Assemble and verify the macOS application and G2 OTA image from one checkout."""
import argparse
from hashlib import sha256
from pathlib import Path
import plistlib
import re
import stat
import subprocess
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[1]
APP = '室内空气.app'
EXECUTABLE = APP + '/Contents/MacOS/RoomAir'
IMAGE = 'RoomAir-BRY88AB151K.ota.bin.raw'
FIRMWARE = b'1.0.0-8778fd-air2.2'
APP_FILES = ('Info.plist', 'MacOS/RoomAir', '_CodeSignature/CodeResources',
             'Resources/AirMarkTemplate.png', 'Resources/AirMarkTemplate@2x.png',
             'Resources/RoomAir.icns')
PORTABLE = (
    'README.md', 'INSTALL.md', 'BUILD.md', 'LICENSE', 'THIRD_PARTY.md',
    'OTA/daikin_stock_ota.py', 'CloudAir/SETUP.md',
    'CloudAir/cloud/package.json', 'CloudAir/cloud/package-lock.json',
    'CloudAir/cloud/schema.sql', 'CloudAir/cloud/worker.mjs',
    *('CloudAir/tools/' + module + '.py' for module in (
        'configure', 'deployment', 'pairing', 'profile_air', 'relay', 'reader_config', 'archive')),
    *('Licenses/' + name + '.txt' for name in (
        'Arduino-ESP32', 'ArduinoJson', 'ESP-IDF', 'certifi', 'libb64', 'micro-ecc', 'newlib-numeric')),
)


def require(condition, message):
    if not condition:
        raise ValueError(message)


def check_app(app):
    subprocess.run(['codesign', '--verify', '--strict', '--deep', app], check=True)
    exe = app / 'Contents/MacOS/RoomAir'
    archs = subprocess.check_output(['lipo', '-archs', exe], text=True).split()
    require(sorted(archs) == ['arm64', 'x86_64'], 'Expected a Universal application')
    info = (app / 'Contents/Info.plist').read_bytes()
    require(info == (ROOT / 'Resources/Info.plist').read_bytes(), 'Unexpected application version')
    return plistlib.loads(info)['CFBundleShortVersionString']


def read(base, name):
    file = base / name
    require(file.is_file() and file.resolve() == file, 'Missing or linked file ' + name)
    data = file.read_bytes()
    require(data, 'Empty file ' + name)
    banned = (b'/Users/', b'/private/var/folders/', b'/private/tmp/', b'/var/folders/',
              b'/Library/Developer/', b'/Applications/Xcode',
              b'/tmp/', b'/home/', b'\\Users\\',
              b'SQLite format 3\x00', b'ghp_', b'github_pat_')
    require(not any(value in data for value in banned), 'Check private data in ' + name)
    # mbedTLS stores the literal PEM delimiters as separate C strings.
    # Only those isolated strings in the ESP32 image are expected here.
    for match in re.finditer(rb'-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY-----', data):
        isolated = (name == IMAGE and data[match.start()-1:match.start()] == b'\0'
                    and data[match.end():match.end()+1] == b'\0')
        require(isolated, 'Unexpected private key header in ' + name)
    require(b'\x30\x77\x02\x01\x01\x04\x20' not in data, 'EC key structure in ' + name)
    require(not re.search(rb'airg2-[0-9a-fA-F]{12}\.', data), 'Endpoint found in ' + name)
    return data


def assemble(files):
    app = files / APP
    version = check_app(app)
    require(re.fullmatch(r'[0-9]+\.[0-9]+\.[0-9]+', version), 'Version format')
    blobs = {name: read(ROOT, name) for name in PORTABLE}
    for rel in APP_FILES:
        name = APP + '/Contents/' + rel
        blobs[name] = read(files, name)
    raw = blobs[IMAGE] = read(files, IMAGE)
    require(352 < len(raw) <= 0x180000 - 32768 and raw[0] == 0xe9 and raw[12:14] == b'\0\0'
            and raw[23] == 1 and raw[288:320].rstrip(b'\0') == b'BRY88AB151K'
            and raw[320:352].rstrip(b'\0') == b'PHICOMM-DAIKIN-1:full'
            and sha256(raw[:-32]).digest() == raw[-32:], 'Unexpected G2 image')
    digest = sha256(raw).hexdigest()
    require(FIRMWARE + b'\0' in raw and FIRMWARE in blobs['INSTALL.md'],
            'Expected the public G2 firmware and matching installation guide')
    require(digest.encode() in blobs['INSTALL.md'], 'Update the published firmware digest')
    require(f'RoomAir-G2-{version}.zip'.encode() in blobs['README.md'], 'Update download links')
    blobs['SHA256SUMS'] = ''.join(
        f'{sha256(data).hexdigest()}  {name}\n' for name, data in sorted(blobs.items())
    ).encode('utf-8')
    return 'RoomAir-G2-' + version, blobs


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--artifacts', type=Path, default=ROOT / 'dist')
    parser.add_argument('--output', type=Path, default=ROOT / 'dist')
    args = parser.parse_args()
    name, blobs = assemble(args.artifacts.resolve())
    folder = args.output.resolve()
    folder.mkdir(parents=True, exist_ok=True)
    target = folder / (name + '.zip')
    checksum = folder / 'SHA256SUMS'
    require(not target.exists() and not checksum.exists(), 'Choose a fresh output directory')
    with tempfile.TemporaryDirectory(dir=folder) as scratch:
        zip_path = Path(scratch) / target.name
        with zipfile.ZipFile(zip_path, 'x') as package:
            for path, data in sorted(blobs.items()):
                entry = zipfile.ZipInfo(name + '/' + path, (2026, 12, 27, 0, 0, 0))
                entry.create_system = 3
                mode = 0o755 if path == EXECUTABLE else 0o644
                entry.external_attr = (stat.S_IFREG | mode) << 16
                package.writestr(entry, data, compress_type=zipfile.ZIP_DEFLATED, compresslevel=9)
        with zipfile.ZipFile(zip_path) as package:
            require(len(package.infolist()) == len(blobs) and not package.testzip(), 'ZIP integrity')
            for key, data in blobs.items():
                require(package.read(name + '/' + key) == data, 'ZIP content mismatch')
        subprocess.run(['ditto', '-x', '-k', zip_path, scratch], check=True)
        extracted = Path(scratch) / name
        check_app(extracted / APP)
        subprocess.run(['shasum', '-a', '256', '-c', 'SHA256SUMS'], cwd=extracted,
                       check=True, stdout=subprocess.DEVNULL)
        line = f'{sha256(zip_path.read_bytes()).hexdigest()}  {target.name}\n'
        with checksum.open('x') as out:
            out.write(line)
        zip_path.rename(target)
    print(line, end='')


if __name__ == '__main__':
    main()
