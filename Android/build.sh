#!/usr/bin/env bash
# Build without a Gradle daemon or runtime dependencies. See Android/README.md.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
platform="${ANDROID_JAR:-$sdk/platforms/android-36/android.jar}"
tools="${ANDROID_BUILD_TOOLS:-$sdk/build-tools/36.0.0}"
if [[ ! -f "$platform" || ! -x "$tools/aapt2" ]]; then
    printf '%s\n' 'Set ANDROID_HOME with Android Platform 36 and Build Tools 36.0.0 installed.' >&2
    exit 1
fi
export PATH="$tools:$PATH"
for tool in javac java jar aapt2 aapt d8 apksigner zipalign node npm zip unzip; do
    command -v "$tool" >/dev/null || { echo "Missing build tool $tool" >&2; exit 1; }
done
out="$root/Android/out"
mkdir -p "$out"
work="$(mktemp -d "$out/tmp.XXXXXXXX")"
trap 'rm -rf -- "$work"' EXIT
mkdir -p "$work"/{classes,dex,assets}

npm --prefix Web run build
node Android/tools/assets.mjs "$work/assets"
aapt2 compile --dir Android/res -o "$work/resources.zip"
aapt2 link -I "$platform" --manifest Android/AndroidManifest.xml -A "$work/assets" \
    -o "$work/base.apk" "$work/resources.zip"
javac --release 8 -classpath "$platform" -Xlint:all,-options -Werror -encoding UTF-8 \
    -d "$work/classes" Android/src/com/qhwork/rayn/*.java
jar --create --file "$work/classes.jar" -C "$work/classes" .
d8 --release --min-api 26 --lib "$platform" --output "$work/dex" "$work/classes.jar"
zip -q -j "$work/base.apk" "$work/dex/classes.dex"
zipalign -P 16 4 "$work/base.apk" "$work/aligned.apk"

if [[ -n "${RAYN_KEYSTORE:-}" || -n "${RAYN_STORE_PASS_FILE:-}" ]]; then
    : "${RAYN_KEYSTORE:?Missing signing keystore}"
    : "${RAYN_STORE_PASS_FILE:?Missing password file}"
    apksigner sign --ks "$RAYN_KEYSTORE" --ks-key-alias "${RAYN_KEY_ALIAS:-rayn}" \
        --ks-pass "file:$RAYN_STORE_PASS_FILE" --v1-signing-enabled true --v2-signing-enabled true \
        --v3-signing-enabled true --v4-signing-enabled false --out "$work/RAYN-Android.apk" "$work/aligned.apk"
    artifact=RAYN-Android.apk
    apksigner verify --verbose --print-certs "$work/$artifact"
else
    artifact=RAYN-unsigned.apk
    mv "$work/aligned.apk" "$work/$artifact"
    echo 'Unsigned build for inspection. Set the two RAYN signing variables to install.'
fi
zipalign -c -P 16 4 "$work/$artifact"
unzip -tq "$work/$artifact"
unzip -p "$work/$artifact" assets/index.html | cmp - "$work/assets/index.html"
aapt dump badging "$work/$artifact" > "$work/badging"
grep -E "^(package:|sdkVersion:|targetSdkVersion:|launchable-activity:|uses-permission:)" "$work/badging"
mv "$work/$artifact" "$out/$artifact"
echo "$out/$artifact"
