"""Verify a release artifact against the exact live client prepared from this checkout."""
import argparse
import base64
import hashlib
from pathlib import Path
import re
import subprocess
from xml.etree import ElementTree
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[2]
if not __debug__:
    raise SystemExit('Run this verification without Python optimization.')
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('apk', type=Path, nargs='?', default=ROOT / 'Android/out/RAYN-Android.apk')
parser.add_argument('--upgrade-from', type=Path, help='check package, version and signing continuity with an older APK')
args = parser.parse_args()
APK = args.apk


def package(path):
    details = subprocess.check_output(['aapt', 'dump', 'badging', str(path)], text=True)
    metadata = re.search(r"^package: name='([^']+)' versionCode='(\d+)' versionName='([^']+)'", details, re.M)
    assert metadata and metadata[1] == 'com.qhwork.rayn', 'Unexpected Android package'
    return details, int(metadata[2]), metadata[3]


def signer(path):
    result = subprocess.check_output(['apksigner', 'verify', '--verbose', '--print-certs', str(path)], text=True)
    for scheme in ('v2', 'v3'):
        assert re.search(f'Verified using {scheme} scheme .+: true', result)
    assert 'Number of signers: 1' in result
    certificate, = re.findall(r'^Signer #\d+ certificate SHA-256 digest: ([0-9a-fA-F]{64})$', result, re.M)
    return certificate.lower()


manifest = ElementTree.parse(ROOT / 'Android/AndroidManifest.xml').getroot()
android = '{http://schemas.android.com/apk/res/android}'
info, code, version = package(APK)
assert str(code) == manifest.get(android + 'versionCode') and version == manifest.get(android + 'versionName')
assert "sdkVersion:'26'" in info
assert "targetSdkVersion:'36'" in info and "application-debuggable" not in info
assert "launchable-activity: name='com.qhwork.rayn.MainActivity'" in info
assert set(re.findall(r"uses-permission[^:]*: name='([^']+)'", info)) == {
    'android.permission.INTERNET', 'android.permission.ACCESS_COARSE_LOCATION'
}
subprocess.run(['zipalign', '-c', '-P', '16', '4', str(APK)], check=True)
current_signer = signer(APK)
if args.upgrade_from:
    _, old_code, old_version = package(args.upgrade_from)
    assert code > old_code, 'The versionCode must increase for an update'
    assert current_signer == signer(args.upgrade_from), 'The signing certificate changed'
    print(f'Verified update identity and version progression from {old_version} ({old_code}) to {version} ({code}).')
with ZipFile(APK) as archive:
    assert archive.testzip() is None
    names = archive.namelist()
    assert len(names) == len(set(names))
    assert not any(n.startswith('lib/') or n.endswith(('.p12', '.jks', '.pass', '.keystore')) for n in names)
    assert {n for n in names if n.startswith('assets/')} == {
        'assets/index.html', 'assets/script.sha256', 'assets/LICENSE', 'assets/NOTICE.md', 'assets/PRIVACY.md'
    }
    dex = archive.read('classes.dex')
    assert dex.startswith(b'dex\n') and f'RAYN/{version} '.encode() in dex, 'Stale WebView user agent'
    for notice in ('LICENSE', 'NOTICE.md', 'PRIVACY.md'):
        assert archive.read('assets/' + notice) == (ROOT / notice).read_bytes(), 'Stale ' + notice
    doc = archive.read('assets/index.html')
    source = (ROOT / 'Web/dist/RAYN.html').read_text(encoding='utf-8').encode()
    relay = b'"https://rayn-weather.majesticshortbread16.chatgpt.site/cma/index.xml"'
    feed = b'"https://alert-feed-worldweather-org.s3.amazonaws.com/cn-cma-xx/rss.xml"'
    assert doc == source.replace(relay, feed, 1)
    assert feed in doc and feed[1:-1] in dex
    assert b'alerts-link' in doc and b'clothing-link' in doc
    assert b'https://www.nmc.cn/publish/alarm.html' in doc
    for endpoint in (
        b'https://geocoding-api.open-meteo.com/v1/search',
        b'https://geocoding-api.open-meteo.com/v1/get',
        b'https://www.wikidata.org/w/api.php',
        b'https://api.ror.org/v2/organizations',
    ):
        assert endpoint in doc and endpoint in dex, 'Web and native lookup policies differ'
    assert b'.chatgpt.site' not in doc and b'<script>window.__RAYN_REVIEW__=' not in doc
    directory = ROOT / 'RAYN/Resources/Assets.xcassets/ChinaPlaces.dataset/ChinaPlaces.tsv'
    codes = [line.partition(b'\t')[0] for line in directory.read_bytes().splitlines()]
    assert len(codes) > 3000 and all(code in doc for code in codes)
    assert b'<meta name="referrer" content="strict-origin"' in doc
    script, = re.findall(b'<script>(.*?)</script>', doc, re.S)
    assert archive.read('assets/script.sha256').strip() == base64.b64encode(hashlib.sha256(script).digest())
print('Verified Android application, two permissions, signatures, alignment, live document and script policy.')
print(hashlib.sha256(APK.read_bytes()).hexdigest(), APK.name)
