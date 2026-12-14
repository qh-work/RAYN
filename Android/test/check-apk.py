"""Verify a release artifact against the exact live client prepared from this checkout."""
import base64
import hashlib
from pathlib import Path
import re
import subprocess
import sys
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[2]
APK = Path(sys.argv[1]) if len(sys.argv) > 1 else ROOT / 'Android/out/RAYN-Android.apk'
info = subprocess.check_output(['aapt', 'dump', 'badging', str(APK)], text=True)
assert "package: name='com.qhwork.rayn'" in info and "sdkVersion:'26'" in info
assert "versionCode='2'" in info and "versionName='1.0.1'" in info
assert "targetSdkVersion:'36'" in info and "application-debuggable" not in info
assert "launchable-activity: name='com.qhwork.rayn.MainActivity'" in info
assert set(re.findall(r"uses-permission[^:]*: name='([^']+)'", info)) == {
    'android.permission.INTERNET', 'android.permission.ACCESS_COARSE_LOCATION'
}
subprocess.run(['zipalign', '-c', '-P', '16', '4', str(APK)], check=True)
certs = subprocess.check_output(['apksigner', 'verify', '--verbose', '--print-certs', str(APK)], text=True)
for scheme in ('v2', 'v3'):
    assert re.search(f'Verified using {scheme} scheme .+: true', certs)
assert 'Number of signers: 1' in certs
with ZipFile(APK) as archive:
    assert archive.testzip() is None
    names = archive.namelist()
    assert len(names) == len(set(names))
    assert not any(n.startswith('lib/') or n.endswith(('.p12', '.jks', '.pass', '.keystore')) for n in names)
    assert {n for n in names if n.startswith('assets/')} == {
        'assets/index.html', 'assets/script.sha256', 'assets/LICENSE', 'assets/NOTICE.md', 'assets/PRIVACY.md'
    }
    assert archive.read('classes.dex').startswith(b'dex\n')
    doc = archive.read('assets/index.html')
    assert doc == (ROOT / 'Web/dist/RAYN.html').read_text(encoding='utf-8').encode()
    assert b'.chatgpt.site' not in doc and b'<script>window.__RAYN_REVIEW__=' not in doc
    directory = ROOT / 'RAYN/Resources/Assets.xcassets/ChinaPlaces.dataset/ChinaPlaces.tsv'
    codes = [line.partition(b'\t')[0] for line in directory.read_bytes().splitlines()]
    assert len(codes) > 3000 and all(code in doc for code in codes)
    assert b'<meta name="referrer" content="strict-origin"' in doc
    script, = re.findall(b'<script>(.*?)</script>', doc, re.S)
    assert archive.read('assets/script.sha256').strip() == base64.b64encode(hashlib.sha256(script).digest())
print('Verified Android application, two permissions, signatures, alignment, live document and script policy.')
print(hashlib.sha256(APK.read_bytes()).hexdigest(), APK.name)
