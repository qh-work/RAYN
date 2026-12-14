#!/bin/bash
# macOS 12+, including the system Bash 3.2 and Xcode Command Line Tools.
set -euo pipefail
unset CDPATH
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
umask 022

usage() {
    cat <<'HELP'
在 Mac 上离线构建 RAYN 天气壁纸

  bash Wallpaper/Tools/package-mac.sh
  bash Wallpaper/Tools/package-mac.sh "/路径/Resources" "/路径/输出目录"

默认从 Wallpaper/dist/Resources 读取资源，在 Wallpaper/dist 生成应用与 ZIP。
自定义相对路径以当前工作目录为准。已有同名文件时请换用新的输出目录。
需要 macOS 12 或更高版本和 Xcode 命令行工具。仅在本机签名，不提交公证。
HELP
}

fail() {
    printf '\n构建未完成。%s\n' "$*" >&2
    exit 1
}

if [[ $# == 1 && ( $1 == -h || $1 == --help ) ]]; then
    usage
    exit 0
fi
if [[ $# != 0 && $# != 2 ]]; then
    usage >&2
    exit 2
fi

root=$(cd -P -- "$(dirname "$0")/.." && pwd -P)
native="$root/Native"
resources=${1-"$root/dist/Resources"}
output=${2-"$root/dist"}
app_name="RAYN Wallpaper.app"
zip_name="RAYN-Wallpaper-macOS.zip"

[[ -n "$resources" && -n "$output" ]] || fail '资源目录和输出目录都不能为空。'
[[ $(uname -s) == Darwin ]] || fail '此脚本需要 macOS 和 Xcode 命令行工具。'
xcode-select -p >/dev/null 2>&1 || fail '请先安装或选择 Xcode 命令行工具。'
sdk=$(xcrun --sdk macosx --show-sdk-path) || fail '找不到 macOS SDK。请检查本机的 Xcode 命令行工具。'
[[ -s "$native/main.m" && -s "$native/Info.plist" ]] || fail '缺少 Native 目录中的源码或 Info.plist，请完整解压项目。'
plutil -lint "$native/Info.plist" >/dev/null || fail 'Info.plist 格式无效。'
resources=$(cd -P -- "$resources" && pwd -P) || fail '找不到 Resources 目录，请先准备壁纸资源。'
[[ -d "$resources/Wallpaper" && ! -L "$resources/Wallpaper" ]] || fail '资源包缺少有效的 Wallpaper 目录。'
# Never include unrelated personal files from a user-selected directory.
files=(AppIcon.icns Wallpaper/index.html)
for file in LICENSE NOTICE.md PRIVACY.md; do
    if [[ -e "$resources/$file" || -L "$resources/$file" ]]; then
        files+=("$file")
    fi
done
for file in "${files[@]}"; do
    [[ -f "$resources/$file" && ! -L "$resources/$file" && -s "$resources/$file" ]] ||
        fail "资源包缺少有效的 $file。资源必须是普通文件且内容不能为空。"
done

[[ "$output" == /* ]] || output="$PWD/$output"
mkdir -p "$output"
output=$(cd -P -- "$output" && pwd -P)
[[ "$output" != "$resources" && "$output" != "$resources/"* ]] || fail '请将输出目录放在 Resources 目录之外。'
for name in "$app_name" "$zip_name"; do
    [[ ! -e "$output/$name" && ! -L "$output/$name" ]] ||
        fail "已保留原有的 $output/$name，请更换输出目录或先移走原文件。"
done

# Create and clean up only our private staging directory on the output volume.
stage=$(mktemp -d "$output/.rayn-build.XXXXXXXX")
cleanup() {
    if [[ "$stage" == "$output"/.rayn-build.???????? && -d "$stage" && ! -L "$stage" ]]; then
        rm -rf -- "$stage"
    fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

app="$stage/$app_name"
exe="$app/Contents/MacOS/RAYNWallpaper"
zip="$stage/$zip_name"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/Wallpaper"
cp "$native/Info.plist" "$app/Contents/Info.plist"
chmod 644 "$app/Contents/Info.plist"
for file in "${files[@]}"; do
    cp "$resources/$file" "$app/Contents/Resources/$file"
    chmod 644 "$app/Contents/Resources/$file"
done

printf '正在为 Apple 芯片和 Intel Mac 构建应用…\n'
xcrun --sdk macosx clang -isysroot "$sdk" -mmacosx-version-min=12.0 \
    -arch arm64 -arch x86_64 -std=gnu17 -fobjc-arc -fblocks -Os \
    -Wall -Wextra -Wno-unused-parameter "$native/main.m" \
    -framework Cocoa -framework CoreGraphics -framework WebKit -o "$exe" ||
    fail '请检查上面的编译信息和 macOS SDK。'
architectures="$(xcrun --sdk macosx lipo -archs "$exe")"
[[ " $architectures " == *" arm64 "* && " $architectures " == *" x86_64 "* ]] || fail '应用缺少所需的处理器架构。'

printf '正在进行本地签名，并校验应用和 ZIP 解压结果…\n'
codesign --force --sign - --timestamp=none "$app" || fail '无法完成本地签名。'
codesign --verify --strict "$app" || fail '应用签名验证失败。'
ditto -c -k --keepParent "$app" "$zip"
ditto -x -k "$zip" "$stage/check"
check="$stage/check/$app_name"
[[ -x "$check/Contents/MacOS/RAYNWallpaper" ]] || fail 'ZIP 中的应用缺少可执行权限。'
codesign --verify --strict "$check" || fail 'ZIP 解压后签名验证失败。'

# With the parent directory as destination, mv -n also protects against a
# concurrent run creating either output while compilation was in progress.
for name in "$app_name" "$zip_name"; do
    mv -n "$stage/$name" "$output/"
    [[ ! -e "$stage/$name" ]] || fail "输出位置已有 $name，已保留原文件。"
done
printf '\n构建和验签通过。\n应用  %s\n压缩包  %s\n' "$output/$app_name" "$output/$zip_name"
printf '应用采用本地临时签名，未经 Apple 公证。\n'
