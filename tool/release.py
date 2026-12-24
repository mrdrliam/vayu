"""Sign GitHub release metadata with an offline Ed25519 key outside the repo."""
import argparse
import base64
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
ASSETS = {
    'macOS': 'Vayu-macOS-AppleSilicon.zip',
    'android': 'Vayu-Android-arm64.apk',
    'windows': 'Vayu-windows-x64.zip',
    'linux': 'Vayu-linux-x64.tar.gz',
    'androidCompact': 'Vayu-Android-arm64-compact.apk',
}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('directory', type=Path)
    parser.add_argument('--key', required=True, type=Path)
    parser.add_argument('--notes', required=True, type=Path)
    args = parser.parse_args()
    key = args.key.resolve()
    if ROOT in key.parents or args.directory.resolve() in key.parents or key.stat().st_mode & 0o077:
        raise SystemExit('Use a private signing key outside the repo and distribution directory')
    openssl = os.environ.get('OPENSSL', 'openssl')
    public = subprocess.check_output([openssl, 'pkey', '-in', key, '-pubout', '-outform', 'DER'])
    dart = (ROOT / 'lib/releases.dart').read_text()
    pin = base64.b64encode(public[-32:]).decode()
    if f"releaseKey = '{pin}'" not in dart:
        raise SystemExit('Unexpected signing key')
    version, build = re.search(r'^version: (\d+\.\d+\.\d+(?:-beta\.\d+)?)\+(\d+)$',
                               (ROOT / 'pubspec.yaml').read_text(), re.M).groups()
    if f"appVersion = '{version}'" not in dart or f'appBuild = {build};' not in dart:
        raise SystemExit('Version mismatch')
    files = {}
    for platform, name in ASSETS.items():
        path = args.directory / name
        files[platform] = dict(name=name, size=path.stat().st_size,
                               sha256=hashlib.sha256(path.read_bytes()).hexdigest())
    data = dict(version=version, build=int(build), channel='beta' if '-' in version else 'stable',
                notes=args.notes.read_text().strip(), files=files)
    payload = json.dumps(data, ensure_ascii=False, separators=(',', ':')).encode()
    with tempfile.TemporaryDirectory() as temp:
        message = Path(temp) / 'payload'
        message.write_bytes(payload)
        sig = subprocess.check_output([openssl, 'pkeyutl', '-sign', '-inkey', key,
                                       '-rawin', '-in', message])
    body = json.dumps(dict(payload=base64.b64encode(payload).decode(),
                           signature=base64.b64encode(sig).decode()))
    if len(body) > 65536:
        raise SystemExit('Release metadata too large')
    (args.directory / 'vayu-update.json').write_text(body + '\n')
    print(f'Signed v{version}+{build} with {len(files)} artifacts')


if __name__ == '__main__':
    main()
