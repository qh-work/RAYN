#!/bin/bash
# Build the real app for both Mac architectures. Execute only the headless
# tests on this Mac, never the wallpaper, its settings or any web view.
set -euo pipefail
unset CDPATH
if [[ $# -ne 0 ]]; then
    echo 'Usage: bash Wallpaper/Tests/check-native.sh' >&2
    exit 2
fi
if [[ "$(uname -s)" != Darwin ]]; then
    echo 'Wallpaper native checks require macOS and the macOS SDK.' >&2
    exit 2
fi

wallpaper="$(cd "$(dirname "$0")/.." && pwd -P)"
host="$(uname -m)"
work="$(mktemp -d "${TMPDIR:-/tmp}/rayn-wallpaper.XXXXXXXX")"
trap 'rm -rf -- "$work"' EXIT
export TMPDIR="$work/" CLANG_MODULE_CACHE_PATH="$work/modules"

sdk="$(xcrun --sdk macosx --show-sdk-path)"
compiler=(xcrun --sdk macosx clang -isysroot "$sdk" -mmacosx-version-min=12.0
    -std=gnu17 -fobjc-arc -fblocks -Wall -Wextra -Wno-unused-parameter -Werror)
frameworks=(-framework Cocoa -framework CoreGraphics -framework WebKit)

"${compiler[@]}" -arch arm64 -arch x86_64 "$wallpaper/Native/main.m" \
    "${frameworks[@]}" -o "$work/RAYNWallpaper"
architectures="$(xcrun --sdk macosx lipo -archs "$work/RAYNWallpaper")"
if [[ " $architectures " != *" arm64 "* || " $architectures " != *" x86_64 "* ]]; then
    printf 'Missing architecture in RAYNWallpaper (%s).\n' "$architectures" >&2
    exit 1
fi
printf 'Wallpaper host built for Apple silicon and Intel. Running local tests on %s.\n' "$host"

"${compiler[@]}" -arch "$host" "$wallpaper/Tests/native-test.m" \
    "${frameworks[@]}" -framework JavaScriptCore -o "$work/native-test"
"$work/native-test"

desktop="$wallpaper/Wallpapers/RAYN-Lake.heic"
if [[ -f "$desktop" ]]; then
    "${compiler[@]}" -arch "$host" "$wallpaper/Tests/desktop-test.m" \
        -framework Foundation -framework CoreGraphics -framework ImageIO -o "$work/desktop-test"
    "$work/desktop-test" "$desktop"
fi
