#!/usr/bin/env bash
set -euo pipefail

# Build a temporary host package so Xcode remains the sole application
# project. No generated fixture, C shim or test adapter joins the tvOS target.
if [[ "$(uname -s)" != Linux ]]; then
    echo 'On macOS run Scripts/verify-mac.command to use the real application bundle.' >&2
    exit 2
fi
cd "$(dirname "$0")/../.."
root="$(mktemp -d "${TMPDIR:-/tmp}/rayn-xctest.XXXXXX")"
trap 'rm -rf "$root"' EXIT
mkdir -p "$root/Sources/RAYN" "$root/Tests"
cp -R Scripts/Linux/COpenSSL "$root/Sources/"
cp RAYN/Models/*.swift RAYN/App/*.swift RAYN/Services/*.swift \
   RAYN/Shared/DateFormatting.swift RAYN/Shared/Localization.swift \
   RAYN/VisualEffects/WeatherTheme.swift Scripts/Linux/HostSupport.swift "$root/Sources/RAYN/"
cp -R RAYNTests "$root/Tests/"
cat > "$root/Package.swift" <<'SWIFT'
// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "RAYNHost",
    targets: [
        .systemLibrary(name: "COpenSSL", pkgConfig: "libcrypto"),
        .target(name: "RAYN", dependencies: ["COpenSSL"]),
        .testTarget(name: "RAYNTests", dependencies: ["RAYN"])
    ],
    swiftLanguageModes: [.v5]
)
SWIFT
export RAYN_TEST_ATLAS="${RAYN_TEST_ATLAS:-$PWD/RAYN/Resources/Assets.xcassets/WeatherAtlas.dataset/WeatherAtlas.bin}"
export RAYN_TEST_CHINA_PLACES="${RAYN_TEST_CHINA_PLACES:-$PWD/RAYN/Resources/Assets.xcassets/ChinaPlaces.dataset/ChinaPlaces.tsv}"
swift test --package-path "$root" --jobs 4
