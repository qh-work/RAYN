# Run RAYN Weather

[Open the web app](https://qh-work.github.io/RAYN/), [install the Android app](../Android/README.md) or [build for Apple TV](#check-the-native-app-on-a-mac). You can also [run the web app locally](#run-the-web-app).

[Check the simulator build and unit tests](https://github.com/qh-work/RAYN/actions/workflows/ci.yml?query=branch%3Arelease%2F1.3-session-refactor). A signed installation and Siri Remote checks on an Apple TV are still pending. This source package includes no signed IPA, TestFlight invitation or App Store build.

Use the [Apple TV source branch](https://github.com/qh-work/RAYN/tree/release/1.3-session-refactor). Start in the directory containing `RAYN.xcodeproj`, `Scripts` and `Web`.

[Mac mini 与 Apple TV 中文安装及验证指南](MAC_MINI.md)

## Check the native app on a Mac

Use full Xcode 27 or later. The checks require a compatible Mac running at least macOS 26 and Ruby 2.6 or later with JSON. Finish Xcode setup, install the tvOS SDKs and tvOS 27 simulator runtime under [Settings → Components](https://developer.apple.com/documentation/xcode/downloading-and-installing-additional-xcode-components), then select that Xcode under **Settings → Locations → Command Line Tools**.

~~~bash
bash Scripts/verify-mac.command
~~~

This checks the project, translations, core logic and tvOS types, builds Debug and runs `RAYNTests` on an Apple TV 4K simulator. No Apple Account, signing or live service check is required. The script reuses a compatible simulator or creates and removes a temporary one.

Append options to the same command to include additional checks.

| Options | Result |
| --- | --- |
| `--release` | Unsigned device SDK build, without installation. |
| `--run --city shanghai --scene current` | Simulator launch with public coordinates, isolated settings and live weather. |
| `--screenshot --city beijing --scene astronomy --wait 20` | PNG from a fresh simulator. Check that the forecast loaded before sharing. |
| `--ui` | Offline Siri Remote tests with isolated settings and synthetic weather in Debug. |
| `--live` | Public weather service checks. Requires internet access. |

Find logs in the printed `.build/verify-mac.XXXXXX/` directory. Open `Unit.xcresult` and any `UI.xcresult` in Xcode. The 36 UI tests cover focus, daily and hourly views, long alerts, failures and layouts in nine languages. A skipped UI test or unreadable UI summary fails the check.

Only the Debug UI runner requests synthetic data. Its weather pages show **UI TEST**. Radar playback uses local timestamps without map tiles. Manual runs and screenshots still use live services. Release builds exclude the test providers.

### Check the bundled map

The home map uses local Natural Earth data. Only the selected city's temperature comes from the forecast. Selecting the map opens live radar, whose tiles are normally disabled in the simulator. Check playback on the TV.

`WeatherAtlasTests` loads the map from the built app to check its layers, labels, coordinates and error handling. To compare the native and web source files offline, run this separate command with Python 3 from the repository root.

~~~bash
python3 Scripts/Atlas/generate.py --check
~~~

Keep `--check` to avoid regenerating files. The command compares both copies and prints the byte count and SHA-256. See the [archive guide](../Scripts/Atlas/README.md) for sources and regeneration.

## Install on your Apple TV

1. Connect the Mac and Apple TV running tvOS 27.0 or later to the same network with IPv6 enabled. On the TV, leave **Settings → Remotes and Devices → Remote App and Devices** open.
2. In **Xcode → Open Developer Tool → [Device Hub](https://developer.apple.com/documentation/xcode/managing-your-simulated-and-physical-devices-in-device-hub)**, choose **+ → Pair Nearby Device…**. Select the TV, click **Next** and enter the code shown on the TV. Pairing [enables developer settings](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device) automatically on tvOS.
3. Sign in under **Xcode → Settings → Apple Accounts**. A free Personal Team can install the default build for personal use.
4. Open `RAYN.xcodeproj`. Under **RAYN app target → Signing & Capabilities**, enable **Automatically manage signing** and select your team. If `com.rayn.weather.tv` is unavailable, use a unique local bundle identifier. Keep signing settings private.
5. Choose the **RAYN** scheme, select the paired TV and [press ⌘R](https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices). Search for a city or choose **Use Current Location**. Upgrades retain the [location preference](../PRIVACY.md).

On the home screen, focus starts on the upper-left city switcher. Move down to the centered temperature, then to the hourly strip. From the hourly heading, move right to the map. The [device checklist](PHYSICAL_DEVICE_RELEASE_CHECKLIST.md) covers daily previews, the four metric cards and focus restoration.

[Personal Team limits](https://developer.apple.com/help/account/basics/about-your-developer-account/) include 10 App IDs, three registered devices and three apps per device. Registrations and provisioning profiles expire after seven days. Rebuild and reinstall in Xcode to renew. Public distribution requires appropriate Apple Developer Program membership and provisioning.

### Troubleshooting and optional WeatherKit

- **Missing TV** — Check network isolation, IPv6, local network permissions and Xcode support for the TV's system version.
- **Missing team** — Check your Apple Account and pending developer agreements in Xcode.
- **WeatherKit** — The default Open-Meteo build needs no WeatherKit entitlement. For the optional adapter, enable WeatherKit on your own App ID and pass `-xcconfig Config/WeatherKit.example.xcconfig` to a separate, locally signed `xcodebuild` invocation. Verify the entitlement and Apple Weather attribution on hardware.

## Run the web app

With Node.js 20 or later and npm, start the built-in local server.

~~~bash
cd Web
npm start
~~~

Open [http://127.0.0.1:4173/](http://127.0.0.1:4173/). Navigate with arrow keys, Enter and Escape, or click or tap. The page requests live weather for Shanghai unless a preset URL or saved favorite selects another city. Device location is optional. Stop the server with **Control-C**.

The served site includes a scoped web app manifest and icons for the Dock and Home Screen. Use **File → Add to Dock** in a supported version of Safari on Mac. A shortcut to the local site still requires the server to be running on that Mac.

To test and build the single-file version, stay in `Web/`. Keep `Scripts/Fixtures/` alongside the web project for lunar tests.

~~~bash
npm ci --ignore-scripts
npm test
npm run build
~~~

The generated `Web/dist/RAYN.html` bundles the city map but still requests live weather. Use the server for the radar's OpenStreetMap base layer. If supplied separately, `RAYN-Preview.html` uses dated samples and searches only its included cities. See the [web guide](../Web/README.md).
