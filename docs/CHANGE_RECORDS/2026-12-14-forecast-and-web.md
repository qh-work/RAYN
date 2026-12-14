# Forecast redesign, web client and Android

14 December 2026 in Shanghai · RAYN Weather 1.3.0 (11) · source candidate

Project by **QHWORK**. This work branches from `c62a497` on `release/1.3`. Review `release/1.3-session-refactor` against that commit. The published versions and the [previous candidate](2026-08-30-1.3-candidate.md) have their own verification records.

## What changed

- Home follows the [Apple Weather reading order](../DESIGN_SYSTEM.md#layout-references). Read the current conditions in the sky, then scan the hour strip, daily ranges, air and map. The phase calendar lives in Astronomy. Each client draws its own sky for the selected city. The Apple TV app also has a [layered icon and static Top Shelf artwork](../../Scripts/Artwork/README.md).
- The tvOS session separates location selection, refreshes, navigation and scene presentation. A new viewer can search without enabling location. Denying permission with no saved place returns focus to search. Previously saved cities and settings carry forward. Day details open hourly measurements for that local day. Back restores the prior selection.
- The [web app](../../Web/README.md) supports keyboard, pointer and touch input. Desktop, tablet and phone layouts share the same data. Drag across a day to explore eight readings or select a different day to compare the same local hour. A failed refresh can retain a dated forecast for the same city in the current tab. Back restores a selected date or observation across an hour or date boundary when it remains available. A [web app manifest](../../Web/manifest.webmanifest) and launch icons support the Dock and Home Screen.
- The [Android app](../../Android/README.md) embeds the live web client and restricts WebView to local code and selected data providers. [On-device search](../../Scripts/Places/README.md) includes 3,188 city and county locations plus 84 Lianyungang townships and subdistricts. The web and Android clients can also browse the hierarchy.
- The [data sources](../DATA_SOURCES.md) supply independent timestamps. Both clients handle missing readings, repeated local hours, rolling air forecasts and radar catalog changes. Solar events and moon phase calculations use the selected date. A shared [Natural Earth atlas](../../Scripts/Atlas/README.md) places temperatures on the local map without a map service request.
- Live screens use provider data. Offline tvOS UI tests opt in to isolated Debug providers. A separate HTML preview uses dated data from six public cities. The [browser gallery](../media/README.md) shows the live web client. The archived tvOS walkthrough predates this work.

## Verification on Linux

The local run used Swift 6.2.3 and Node.js 24.22.3. Weather service checks used public locations on 13 and 14 December UTC. Service coverage and observations can change.

| Check | Result |
| --- | --- |
| Project and artwork | 61 Swift file memberships across three targets, 13 PNG exports checked for scale, dimensions and format, foreground alpha checked |
| Languages | Complete catalogs for nine locales |
| Map | Native and web data match at 1,877,124 bytes. [Digest and provenance](../../PROVENANCE.md#sha-256-checksums) |
| Swift production models and providers | 212 deterministic checks passed. Swift 6 type checks passed with warnings treated as errors for both Debug and non-Debug host code. |
| XCTest | 97 host cases passed. The simulator also ran three packaged-localization tests. |
| Public providers | 14 checks passed across Open-Meteo weather, air and marine, NWS alerts, NOAA timeline and radar imagery, and RainViewer history |
| Mac helper | 16 command simulations passed, including cleanup after failure, invalid result summaries and skipped UI cases |
| Browser logic | 119 Node tests passed |
| Browser interactions | Chromium and Linux WebKit passed at 1920×1080, 1366×768, 1024×768, 768×1024, 390×844 and 320×640 with intercepted responses |
| City search | Chromium and Linux WebKit passed all six layout and offline lookup scenarios. Live weather and air data loaded for Lianyungang, its six districts and counties, and Huaguoshan. |
| Android | Release APK verified for v2/v3 signatures, alignment, permissions and matching embedded HTML. The signed app installed, opened and displayed local city results in an offline Android 13 virtual device. One run on the software-rendered emulator stalled during keyboard input and the WebView renderer exited. The native recovery screen appeared. Physical devices and mainland network access remain unverified. |
| Single-file builds | Both engines loaded the bundled HTML at a local HTTP address. The preview switched cities, opened details and played New York radar without outbound requests. The live build requested weather and air. Local file permissions vary by browser. |

The suites overlap. Counts describe each run independently. Swift syntax and temporary substitute interfaces provided additional checks on Linux. These cannot validate Apple's SDK declarations, the compiled asset catalog, actual focus movement or rendering.

### Reproduce the Linux checks

Run from the repository root with a Swift 6.2 toolchain, OpenSSL development files, Ruby, Python 3 and Node.js 20 or later. Follow the [browser test setup](../../Web/README.md#检查改动) to install the two Playwright engines. The last command needs network access.

~~~sh
ruby Scripts/check-project.rb
ruby Scripts/validate-localizations.rb
ruby Scripts/Checks/verify-mac.rb
python3 Scripts/Atlas/generate.py --check
python3 Scripts/Places/generate.py --check
bash Scripts/validate-core.sh
bash Scripts/Linux/test-xctest.sh
npm --prefix Web test
npm --prefix Web ci
npm --prefix Web run build
python3 Web/test/browser.py
python3 Web/test/cities.py
bash Scripts/validate-live-providers.sh
~~~

## Apple platform checks

[GitHub Actions on revision `502f145`](https://github.com/qh-work/RAYN/actions/runs/49194822355) built the app with Xcode 27.1 and ran all 100 `RAYNTests` cases with no failures on the tvOS 27.0 simulator. The run also checked the device SDK types, the nine localizations and all 212 core cases. It did not perform signing or run the Siri Remote UI suite.

Use the [Mac mini guide](../MAC_MINI.md) with Xcode 27, a tvOS 27 simulator and the tvOS device SDK.

~~~sh
bash Scripts/verify-mac.command --release --ui --live
bash Scripts/verify-mac.command --run --city shanghai --scene current
~~~

Run the Release build and all 36 Siri Remote UI cases on a Mac. Run through the [device checklist](../PHYSICAL_DEVICE_RELEASE_CHECKLIST.md) on a signed install, including VoiceOver, launch artwork, MapKit handoff, motion settings and performance. Verify WeatherKit separately if enabled. Check the public web client in Safari on actual Apple devices.
