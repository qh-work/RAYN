# RAYN Weather

English · [简体中文](README.zh-CN.md) · [Apple TV installation](docs/INSTALLATION.md) · [Web guide](Web/README.md) · [Android](Android/README.md) · [Windows](Windows/README.md) · [Developer handoff (中文)](docs/HANDOFF.md)

RAYN brings the local forecast to Apple TV, Windows, Android and the browser. Check the temperature and daily range at a glance. Pick an hour, a day or a reading for the detail behind it.

[Open the web app](https://qh-work.github.io/RAYN/) · [Alternate site](https://rayn-weather.majesticshortbread16.chatgpt.site) · [Single HTML file](https://qh-work.github.io/RAYN/downloads/web-v1.0.6/RAYN.html) · [Android 1.0.3](https://qh-work.github.io/RAYN/downloads/android-v1.0.3/RAYN-Android.apk) · [Windows x64](https://qh-work.github.io/RAYN/downloads/windows-v1.0.6/RAYN.exe)

**Apple TV 1.3.0 build 13 is a source preview.** [View simulator builds and test results](https://github.com/qh-work/RAYN/actions/workflows/ci.yml?query=branch%3Arelease%2F1.3-session-refactor). Remote navigation and a signed installation on a physical TV still need verification. There is no App Store or TestFlight release.

![Shanghai at night in the web client. The hourly forecast sits beside a map, with daily ranges, air quality and four smaller readings below.](docs/media/web/shanghai.jpg)

These are [live web captures](docs/media/README.md). See [New York in daylight](docs/media/web/new-york.jpg), [tablet](docs/media/web/tablet.jpg), [phone](docs/media/web/phone.jpg), [hourly outlook](docs/media/web/hours.jpg), [day inspector](docs/media/web/day.jpg), [air quality](docs/media/web/air.jpg) and [astronomy](docs/media/web/astronomy.jpg). Older tvOS captures are marked separately.

## What to wear and weather alerts

Open the two controls below the hourly strip on the web and Android, or at the top of the native Windows forecast. On Apple TV, open the current reading for outfit details or use the alerts control for official reports and risk times.

RAYN uses the apparent temperature when available and considers wind, precipitation, UV and the daily temperature range. The six-hour outlook identifies weather risks locally. Open the alerts view for a named mainland Chinese city or district to consult a limited selection of recent official bulletins. A listed message may already have been superseded. A missing one cannot establish that the area is safe. Recognized US locations can receive active NWS alerts. These are in-app views. Follow local authorities for urgent decisions.

## Optional QWeather forecasts

[Windows 1.0.6 portable ZIP](https://qh-work.github.io/RAYN/downloads/windows-v1.0.6/RAYN-Windows-x64-1.0.6.zip) and the browser app default to Open-Meteo. You can use an individual QWeather account for current, hourly and daily forecasts. See the [Windows guide](Windows/README.md) or [web settings](Web/README.md). A full update uses three requests against your own quota. No shared credentials are included.

## Windows desktop

[Build the native x64 app](Windows/README.md) for Windows 10 or 11. Drag the widget to position it. Right-click to select a small, medium or large layout. Double-click to open a Win32 forecast window with hourly conditions, ten-day ranges and air quality. Both views use the same process. Close the forecast to leave the widget running, or exit from the notification area.

## Android and local city search

The [Android app](Android/README.md) bundles the interface, map artwork and city directory. It requires Android 8.0 or later and a WebView based on Chromium 108 or newer. Search by name, pinyin or administrative code. You can also browse by province, city and district. Live forecasts require internet access.

Enter a place or university name and choose a city or district by region and country. The online directory may list a different city from a particular campus.

## Run on a Mac

### Apple TV

Install Xcode 27 or newer and the tvOS 27 simulator runtime. From the repository root, run the following command to check the project and open the simulator using Shanghai’s public coordinates and live providers.

```sh
bash Scripts/verify-mac.command --run --city shanghai --scene current
```

For a regular first launch, open [RAYN.xcodeproj](RAYN.xcodeproj), select the RAYN scheme and press **⌘R**. Choose a city or request approximate location. Existing saved places and preferences carry over. For a physical Apple TV, follow the [pairing and signing guide](docs/INSTALLATION.md). The optional WeatherKit configuration needs its own entitlement.

### Browser

Open the [single-file edition](https://qh-work.github.io/RAYN/downloads/web-v1.0.6/RAYN.html) or choose **Save link as** to keep `RAYN.html` on your device. Live data needs an internet connection. Some phone preview apps restrict local HTML.

For source development, install Node.js 20 or newer, run the following and open [the local page](http://127.0.0.1:4173/).

```sh
cd Web
npm start
```

The Simplified Chinese web client opens on Shanghai by default. Search, save cities or opt in to location. You can run the source directly. Install the locked development dependencies only when [building standalone HTML](Web/README.md).

## Explore the forecast

| Area | What to look for |
| --- | --- |
| Current weather | City, temperature, condition and daily extremes. Select the temperature for feels-like readings, clothing guidance and detailed conditions. |
| Hourly | Sunrise and sunset appear at their actual times. Select a forecast hour or open the 24-hour chart. The heading gives priority to official warnings. |
| Daily | All days share one temperature scale. The white marker shows today’s reading. Open any day for the forecast by hour where available. |
| Air and local conditions | European AQI, six pollutant trends, UV, wind direction, gusts, humidity and dew point. Each source reports its own availability. |
| Map and radar | Browse recent precipitation observations by time. The local map labels nearby places. Only the selected city carries a temperature. |
| Astronomy | Follow daylight, explore the 14-day lunar calendar and view marine conditions where coverage exists. |

On TV, use the Siri Remote to move focus, Select to open an item and Back to return. The home preview shows six days, or five at the far viewing distance. Select its heading to open the full list. Settings include scene order, optional automatic rotation, viewing distance, night dimming, wake behavior and motion controls.

The native client follows the system language. English, French, German, Spanish, Italian, Japanese, Korean, Simplified Chinese and Traditional Chinese are supported. Provider names and original official warnings can use the source language.

## Data and privacy

- Open-Meteo supplies the default forecast, geocoding, air quality and marine data. The European AQI uses CAMS model data and can differ from local monitoring stations and other AQI scales.
- Identified US locations can receive National Weather Service alerts. Radar uses NOAA in the contiguous US and RainViewer for other regions or fallback. Missing echoes may reflect incomplete coverage.
- Solar position, reported clouds, visibility, wind and precipitation inform the sky. Lunar illumination is calculated locally over a NASA lunar surface visualization.
- The normal clients use real provider responses. The browser labels older readings and suppresses expired forecasts. Offline review builds and Debug UI fixtures are isolated from normal startup.
- Public services have licensing and usage limits. Read [Data sources](docs/DATA_SOURCES.md), [Notices](NOTICE.md) and [Privacy](PRIVACY.md) before deploying. Consult official sources for emergencies, aviation and marine navigation.

## Development

| Task | Starting point |
| --- | --- |
| Understand the design | [Design system](docs/DESIGN_SYSTEM.md) · [Architecture](docs/ARCHITECTURE.md) |
| Verify changes | [Build 11 change record](docs/CHANGE_RECORDS/2026-12-14-forecast-and-web.md) · [Hardware checklist](docs/PHYSICAL_DEVICE_RELEASE_CHECKLIST.md) |
| Track the project | [Changelog](CHANGELOG.md) · [Roadmap](docs/ROADMAP.md) · [Releases](https://github.com/qh-work/RAYN/releases) |
| Contribute | [Contributing](CONTRIBUTING.md) · [Code of conduct](CODE_OF_CONDUCT.md) · [Security](SECURITY.md) |

**QHWORK** created and maintains RAYN Weather. See [Authors](AUTHORS.md) and the [signed origin record](PROVENANCE.md). Original code and artwork are available under the [MIT License](LICENSE). Third-party content, services and trademarks retain their respective terms. RAYN is independent of Apple and the listed data providers.
