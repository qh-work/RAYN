#!/bin/bash
set -euo pipefail

# Compile the real application models and services. Test fixtures and Linux
# host support live outside the Xcode application target.
repo_root="$(cd "$(dirname "$0")/.." && pwd)"
test_output="$(mktemp -d "${TMPDIR:-/tmp}/rayn-core.XXXXXX")"
trap 'rm -rf "$test_output"' EXIT
cd "$repo_root"

core_sources=(
  RAYN/Models/*.swift
  RAYN/App/*.swift
  RAYN/Services/*.swift
  RAYN/Shared/DateFormatting.swift
  RAYN/Shared/Localization.swift
  RAYN/VisualEffects/WeatherTheme.swift
)
case "${1:-}" in
  "") checks=(Scripts/CoreChecks.swift Scripts/Checks/*.swift RAYNTests/ForecastFixture.swift) ;;
  --live) checks=(Scripts/LiveProviderChecks.swift) ;;
  --tvos-typecheck) checks=() ;;
  *) echo "Usage: $0 [--live|--tvos-typecheck]" >&2; exit 2 ;;
esac

if [[ "$(uname -s)" == Darwin ]]; then
  core_sources+=(RAYN/Shared/PerformanceMonitor.swift)
  if [[ "${1:-}" == "--tvos-typecheck" ]]; then
    ruby Scripts/check-project.rb
    xcrun --sdk appletvos swiftc -swift-version 5 -typecheck \
      -target arm64-apple-tvos27.0 \
      -sdk "$(xcrun --sdk appletvos --show-sdk-path)" \
      -module-cache-path "$test_output/modules" \
      "${core_sources[@]}" RAYN/Features/Broadcast/RadarTileMapView.swift
    printf 'tvOS provider and MapKit typecheck passed.\n'
    exit 0
  fi
  compiler=(xcrun --sdk macosx swiftc -swift-version 5
    -target "$(uname -m)-apple-macosx26.0"
    -sdk "$(xcrun --sdk macosx --show-sdk-path)")
else
  if [[ "${1:-}" == "--tvos-typecheck" ]]; then
    echo "tvOS type checking requires Xcode and the tvOS SDK on macOS." >&2
    exit 2
  fi
  compiler=(swiftc -j 4 -swift-version 6 -warnings-as-errors -I Scripts/Linux/COpenSSL)
  core_sources+=(Scripts/Linux/HostSupport.swift)
fi

"${compiler[@]}" "${core_sources[@]}" "${checks[@]}" -o "$test_output/checks"
"$test_output/checks"

if [[ "$(uname -s)" == Darwin && -z "${1:-}" ]]; then
  bash Wallpaper/Tests/check-native.sh
fi
