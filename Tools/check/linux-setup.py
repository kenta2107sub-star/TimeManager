#!/usr/bin/env python3
"""linux-xctest.py が使う Swift 5.9.2 を、Docker 公式の swift:5.9.2-jammy から取り出す（クラウド用。約0.8GB）。

使い方: python3 Tools/check/linux-setup.py <空の置き場所>
download.swift.org へ出られない環境のため、許可済みの registry-1.docker.io を使う。root で動かす。
"""
import hashlib, json, os, subprocess, sys, urllib.request

if len(sys.argv) != 2: sys.exit(__doc__)
ROOT = os.path.abspath(sys.argv[1]); os.makedirs(ROOT, exist_ok=True)
if os.listdir(ROOT): sys.exit(f'{ROOT} は空ではない')
BASE = 'https://registry-1.docker.io/v2/library/swift/'
MANIFEST = 'sha256:63d4b457dd90f18e344c92a3ea2fbd40fccd4b6c5e3c6a4258e205a3af99929f'  # linux/amd64
token = json.load(urllib.request.urlopen('https://auth.docker.io/token?service=registry.docker.io&scope=repository:library/swift:pull'))['token']

class DropAuth(urllib.request.HTTPRedirectHandler):   # 転送先の置き場所には、認証の印を渡さない
    def redirect_request(self, req, fp, code, msg, headers, url): return urllib.request.Request(url)
opener = urllib.request.build_opener(DropAuth)
def get(path, accept=''): return opener.open(urllib.request.Request(BASE + path, headers={'Authorization': 'Bearer ' + token, 'Accept': accept or '*/*'}))

raw = get('manifests/' + MANIFEST, 'application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.v2+json').read()
assert 'sha256:' + hashlib.sha256(raw).hexdigest() == MANIFEST
for layer in json.loads(raw)['layers']:
    digest, path = hashlib.sha256(), ROOT + '.layer'
    with get('blobs/' + layer['digest']) as source, open(path, 'wb') as out:
        while block := source.read(1 << 20): out.write(block); digest.update(block)
    assert 'sha256:' + digest.hexdigest() == layer['digest']
    subprocess.run(['tar', 'xzf', path, '-C', ROOT], check=True, stderr=subprocess.DEVNULL); os.remove(path)
    print('展開', layer['size'], flush=True)

# 絶対パスのリンクが、展開時にただのファイルへ置き換わることがある
loader = ROOT + '/usr/lib64/ld-linux-x86-64.so.2'
if not os.path.islink(loader):
    os.remove(loader); os.symlink('../lib/x86_64-linux-gnu/ld-linux-x86-64.so.2', loader)
for name, minor in (('null', 3), ('urandom', 9)):
    if not os.path.exists(f'{ROOT}/dev/{name}'): subprocess.run(['mknod', '-m', '666', f'{ROOT}/dev/{name}', 'c', '1', str(minor)], check=True)
os.makedirs(ROOT + '/work', exist_ok=True)
subprocess.run(['cp', '-a', '/usr/share/zoneinfo/.', ROOT + '/usr/share/zoneinfo/'], check=True)
subprocess.run(['mount', '-t', 'proc', 'proc', ROOT + '/proc'], check=True)
sys.exit(subprocess.run(['chroot', ROOT, '/usr/bin/swiftc', '--version']).returncode)
