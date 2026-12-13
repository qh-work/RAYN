#!/bin/bash
# Compatible with the Bash 3.2 bundled with macOS. No personal signing
# settings, Apple Account or physical device are required for this check.
set -euo pipefail
umask 077
unset CDPATH

usage() {
    cat <<'HELP'
在 Mac 上验证 RAYN Weather

  bash Scripts/verify-mac.command
  bash Scripts/verify-mac.command --release
  bash Scripts/verify-mac.command --ui
  bash Scripts/verify-mac.command --live
  bash Scripts/verify-mac.command --run --city shanghai --scene astronomy
  bash Scripts/verify-mac.command --screenshot --city new-york --scene daily

默认检查工程、本地化、核心逻辑与 tvOS 类型，然后在 Apple TV 4K 模拟器上构建并执行单元测试。
  --release       另用实体设备 SDK 编译完整 Release 应用，不签名、不安装
  --live          联网检查公开坐标的天气服务
  --ui            离线运行 Siri Remote 界面测试，使用隔离的测试数据
  --run           打开模拟器并用公开城市启动 Debug 应用
  --screenshot    在独立临时模拟器上运行并截图，文件写入 .build 下本次验证目录
  --city 名称     beijing、shanghai、shenzhen、new-york、london 或 vancouver
  --scene 页面    current、hourly、daily、radar、airQuality 或 astronomy
  --wait 秒数     截图前等待 1 至 180 秒，默认 15 秒
  -h, --help      显示帮助

只有 --live、--run 和 --screenshot 请求实时服务。脚本不会给实体 Apple TV 安装应用，也不会发布代码或截图。
HELP
}

fail() {
    printf '\n未通过  %s\n' "$*" >&2
    exit 1
}

run_check() {
    local title="$1" log="$out/$2.log"
    shift 2
    printf '\n正在%s…\n' "$title"
    if "$@" >"$log" 2>&1; then
        printf '通过  %s\n' "$title"
    else
        fail "$title。请在本机查看 $log"
    fi
}

run_tests() {
    local suite="$1" title="$2" log="$out/$3.log" target="$4"
    local bundle="$out/$suite.xcresult" json="$out/$suite.summary.json" summary_log="$out/$suite.summary.log"
    local counts passed failed skipped
    printf '\n正在执行%s…\n' "$title"
    if ! "${build[@]}" -resultBundlePath "$bundle" "-only-testing:$target" test >"$log" 2>&1; then
        fail "$title。请查看 $log"
    fi
    [ -d "$bundle" ] || fail "未找到${title}结果包。请检查 $log 后重试。"

    # A successful xcodebuild invocation can still have zero executed tests.
    # Keep the complete xcresult and diagnostics local even on failure.
    if ! xcrun xcresulttool get test-results summary --path "$bundle" >"$json" 2>"$summary_log" ||
       ! counts=$(ruby -rjson -e '
           summary = JSON.parse(File.read(ARGV.fetch(0)))
           counts = %w[passedTests failedTests skippedTests].map do |key|
             value = summary.fetch(key)
             abort "Invalid count for #{key}" unless value.is_a?(Integer) && value >= 0
             value
           end
           puts counts.join(" ")
       ' "$json" 2>>"$summary_log"); then
        fail "无法核实${title}结果。请用 Xcode 打开 $bundle，详情见 $summary_log"
    fi
    read -r passed failed skipped <<<"$counts"
    printf '测试结果  通过 %s  失败 %s  跳过 %s\n' "$passed" "$failed" "$skipped"
    [ "$failed" -eq 0 ] || fail "有失败的用例。请检查 $bundle"
    [ "$passed" -gt 0 ] || fail "没有实际通过的用例。请检查测试方案、跳过原因和 $bundle"
    if [ "$suite" = UI ] && [ "$skipped" -ne 0 ]; then
        fail "离线 UI 测试跳过了 $skipped 项。请检查 $bundle"
    fi
    printf '通过  %s\n' "$title"
}

open_simulator_viewer() {
    local developer app
    developer=$(xcode-select --print-path 2>/dev/null || :)
    if [ -n "$developer" ]; then
        for app in "$developer/Applications/Device Hub.app" "$developer/Applications/DeviceHub.app"; do
            if [ -d "$app" ] && open "$app"; then return 0; fi
        done
    fi
    open -a "Device Hub" || open -a Simulator --args -CurrentDeviceUDID "$udid"
}

ui=0
release=0
live=0
run=0
capture=0
city=shanghai
scene=current
wait_seconds=15
while [ "$#" -gt 0 ]; do
    case "$1" in
        -h|--help) usage; exit 0 ;;
        --live) live=1 ;;
        --release) release=1 ;;
        --ui) ui=1 ;;
        --run) run=1 ;;
        --screenshot) capture=1 ;;
        --city|--scene|--wait)
            [ "$#" -ge 2 ] || fail "$1 需要一个参数。"
            case "$1" in
                --city) city="$2" ;;
                --scene) scene="$2" ;;
                --wait) wait_seconds="$2" ;;
            esac
            shift ;;
        *) fail "无法识别参数。使用 --help 查看用法。" ;;
    esac
    shift
done

case "$city" in
    beijing|shanghai|shenzhen|new-york|london|vancouver) ;;
    *) fail "请使用 --help 列出的公开城市。" ;;
esac
case "$scene" in
    current|hourly|daily|radar|airQuality|astronomy) ;;
    *) fail "请使用 --help 列出的页面。" ;;
esac
if ! [[ "$wait_seconds" =~ ^[1-9][0-9]?[0-9]?$ ]] || [ "$wait_seconds" -gt 180 ]; then
    fail "--wait 需要 1 至 180 的整数。"
fi

cd "$(dirname "$0")/.."
[ -f RAYN.xcodeproj/project.pbxproj ] || fail "找不到 RAYN 工程。请先完整解压项目，再运行脚本。"
[ "$(uname -s)" = Darwin ] || fail "此脚本需要 macOS 和 Xcode 27。Linux 核心验证请运行 bash Scripts/validate-core.sh。"
for tool in ruby xcodebuild xcrun plutil; do
    command -v "$tool" >/dev/null || fail "缺少 $tool。请安装完整版 Xcode 及 Ruby。"
done
version=$(xcodebuild -version 2>/dev/null | awk '/^Xcode /{print $2; exit}') ||
    fail "请先打开完整版 Xcode 完成初始化，并在 Settings → Locations 选择其命令行工具。"
if ! [[ "$version" =~ ^[0-9]+(\.[0-9]+)*$ ]] || [ "${version%%.*}" -lt 27 ]; then
    fail "此工程需要 Xcode 27 或更高版本。"
fi
xcodebuild -checkFirstLaunchStatus >/dev/null 2>&1 || fail "请打开 Xcode 完成首次初始化。"
for sdk in appletvos appletvsimulator; do
    sdk_version=$(xcrun --sdk "$sdk" --show-sdk-version 2>/dev/null) || fail "缺少 $sdk SDK。请在 Xcode → Settings → Components 安装 tvOS。"
    if ! [[ "$sdk_version" =~ ^[0-9]+(\.[0-9]+)*$ ]] || [ "${sdk_version%%.*}" -lt 27 ]; then
        fail "$sdk SDK 需要 27.0 或更高版本。"
    fi
    printf '%s SDK  %s\n' "$sdk" "$sdk_version"
done
printf 'Xcode  %s\n' "$version"

mkdir -p .build
out=$(mktemp -d .build/verify-mac.XXXXXX)
derived="$PWD/.build/DerivedData-mac"
printf '本机日志和测试结果写入 %s\n' "$out"
run_check "检查 Xcode 工程引用与版本" project ruby Scripts/check-project.rb
run_check "检查多语言资源" languages ruby Scripts/validate-localizations.rb
run_check "检查核心逻辑" core bash Scripts/validate-core.sh
run_check "检查 tvOS SDK 类型" typecheck bash Scripts/validate-core.sh --tvos-typecheck

# Keep screenshots independent of any existing app, user preferences or
# location history. Ordinary runs reuse compatible devices when available.
select_simulator() {
    xcrun simctl list --json 2>"$out/simctl-list.log" | ruby Scripts/select-tvos-simulator.rb "$@"
}
if [ "$capture" -eq 1 ]; then
    selection=$(select_simulator --fresh)
else
    selection=$(select_simulator)
fi
IFS=$'\t' read -r mode runtime_version runtime_id preferred <<<"$selection"
printf '\nApple TV 4K  ·  tvOS %s\n' "$runtime_version"

owned_device=""
cleanup() {
    local result=$?
    trap - EXIT INT TERM
    if [ -n "$owned_device" ]; then
        xcrun simctl shutdown "$owned_device" >/dev/null 2>&1 || :
        if ! xcrun simctl delete "$owned_device" >/dev/null 2>&1; then
            printf '未能移除临时模拟器 %s。请在 Device Hub 中检查。\n' "$sim_name" >&2
            result=1
        fi
    fi
    exit "$result"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

valid_udid() { [[ "$1" =~ ^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$ ]]; }
case "$mode" in
    existing)
        udid="$preferred"
        valid_udid "$udid" || fail "simctl 返回了无效的模拟器标识。" ;;
    create)
        sim_name="RAYN-${out##*/}"
        udid=$(xcrun simctl create "$sim_name" "$preferred" "$runtime_id" 2>"$out/simctl-create.log") ||
            fail "未能创建临时 Apple TV 4K 模拟器。请检查磁盘空间、tvOS 组件和 $out/simctl-create.log"
        valid_udid "$udid" || fail "无法确认新模拟器的标识。请在 Xcode 检查 $sim_name。"
        owned_device="$udid" ;;
    *) fail "未能选择 tvOS 27 的 Apple TV 4K 模拟器。" ;;
esac

build=(xcodebuild -project RAYN.xcodeproj -scheme RAYN -configuration Debug
       -destination "platform=tvOS Simulator,id=$udid"
       -derivedDataPath "$derived" CODE_SIGNING_ALLOWED=NO)
run_check "构建模拟器应用" build "${build[@]}" build
run_tests Unit "单元测试" tests RAYNTests

if [ "$release" -eq 1 ]; then
    run_check "使用 tvOS 设备 SDK 构建未签名 Release 应用" release \
        xcodebuild -project RAYN.xcodeproj -scheme RAYN -configuration Release \
        -destination 'generic/platform=tvOS' -derivedDataPath "$derived" CODE_SIGNING_ALLOWED=NO build
fi
if [ "$ui" -eq 1 ]; then
    run_tests UI "离线 Siri Remote 界面测试" ui RAYNUITests
fi
if [ "$live" -eq 1 ]; then
    run_check "检查联网服务" live bash Scripts/validate-live-providers.sh
fi

if [ "$run" -eq 1 ] || [ "$capture" -eq 1 ]; then
    app="$derived/Build/Products/Debug-appletvsimulator/RAYN.app"
    [ -d "$app" ] || fail "找不到 Debug 版 RAYN.app。请检查 $out/build.log"
    bundle=$(plutil -extract CFBundleIdentifier raw -o - "$app/Info.plist" 2>"$out/bundle.log") ||
        fail "未能读取应用 Bundle ID。请检查 $out/bundle.log"
    [ -n "$bundle" ] || fail "未能读取应用的 Bundle ID。"
    run_check "启动模拟器" boot xcrun simctl bootstatus "$udid" -b
    run_check "安装 Debug 应用到模拟器" install xcrun simctl install "$udid" "$app"
    # A manual run always uses the public providers, even in a shell that
    # previously launched a UI test through simctl.
    unset SIMCTL_CHILD_RAYN_UI_TEST_WEATHER SIMCTL_CHILD_RAYN_UI_TEST_SCENARIO
    run_check "以公开城市 $city 打开 $scene" launch env \
        SIMCTL_CHILD_RAYN_CAPTURE_LOCATION="$city" \
        SIMCTL_CHILD_RAYN_CAPTURE_FAVORITES="$city,shanghai,beijing,new-york,london" \
        SIMCTL_CHILD_RAYN_KEEP_CONTROLS_VISIBLE=1 \
        SIMCTL_CHILD_RAYN_INITIAL_SCENE="$scene" \
        xcrun simctl launch --terminate-running-process "$udid" "$bundle"
    if [ "$run" -eq 1 ]; then
        if ! open_simulator_viewer >"$out/viewer.log" 2>&1; then
            printf '应用已启动。请在 Xcode → Open Developer Tool → Device Hub 中查看。\n' >&2
        fi
        printf '若未显示画面，请在侧边栏选择已启动的 tvOS %s Apple TV 4K。\n' "$runtime_version"
    fi
    if [ "$capture" -eq 1 ]; then
        printf '等待 %s 秒后捕获当前画面。截图可能包含加载或错误状态。\n' "$wait_seconds"
        sleep "$wait_seconds"
        image="$out/$city-$scene.png"
        run_check "保存模拟器截图" screenshot xcrun simctl io "$udid" screenshot --type=png "$image"
        [ -s "$image" ] || fail "截图文件为空。"
        printf '截图保存在 %s\n' "$image"
    fi
    if [ "$run" -eq 1 ] && [ -n "$owned_device" ] && [ -t 0 ]; then
        printf '使用完毕后按回车键移除本次临时模拟器。'
        read -r _ || :
    fi
fi
printf '\n本次所选验证已完成。完整记录见 %s\n' "$out"
