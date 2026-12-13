# RAYN Weather

RAYN is a native weather app for Apple TV with a companion web client. Both put the selected place, temperature, condition and daily range in the sky above the forecast. The clouds, rain, snow and sunlight respond to weather data. Local vector geography keeps the home map available without an extra provider request.

## Find a forecast

| Question | Where to look |
| --- | --- |
| Will the rain last? | Start with the hourly heading and the probability under each symbol. Select an hour to see temperature, wind and precipitation. |
| Which day will be warmer? | Read the shared scale beside each day. Open a date to see how that day develops. Missing hours stay blank. |
| How is the air? | Open the European AQI card and pick a pollutant. A measurement time and a separate receipt time identify the source data. |
| Where has it rained? | Open the map to play the last two hours of available radar observations. Each frame has its own timestamp. |
| How much daylight remains? | Open Astronomy for sunrise, sunset, daylight duration, the solar path and the 14-day moon calendar. Nearby sea conditions appear where available. |

## Living room

The [SwiftUI client](../RAYN) uses the Siri Remote, tvOS focus sections and a configurable viewing distance. The home preview keeps five or six day rows visible. Select the forecast heading for the full list. Automatic rotation is optional and pauses for detail views. Settings also control night dimming, screen wake, preferred units and motion.

A new user can search for a city or request approximate location. Previously saved places are still available. The app follows the system language across nine catalog locales. The deployment target is tvOS 27. Installing on physical hardware requires signing in Xcode. See the [installation guide](INSTALLATION.md).

## Desk and pocket

The [web client](../Web/README.md) is in Simplified Chinese. It uses standard browser APIs with keyboard and touch navigation. A wide layout spans six columns. On a portrait tablet the forecast and other readings stack in parallel. A phone keeps the hour strip and day list together before the air, map and other readings. Select a weather measurement to explore one of eight hourly series for a day.

The first visit opens Shanghai. A viewer can explicitly save cities, switch among them, or request their current location. The page can be served from static files or built as one HTML file. Forecasts still require internet access. A separately labelled preview can carry pre-recorded public observations for offline review.

## Project status and boundaries

[Build 11](CHANGE_RECORDS/2026-12-14-forecast-and-web.md) is a source candidate. It still needs Apple SDK, simulator, hardware, performance and accessibility checks. Earlier physical-device captures document earlier revisions. Apple TV 4K with A12 remains a reference device for [release checks](PHYSICAL_DEVICE_RELEASE_CHECKLIST.md).

[Providers](DATA_SOURCES.md) have independent coverage, licensing and availability. The European AQI and local official indices can differ. Radar is historical and gaps in coverage are possible. NWS alerts require an identified US region. Consult official safety information for emergencies, aviation and navigation.

[Architecture](ARCHITECTURE.md) describes provider boundaries, clocks and request lifetimes. [Design](DESIGN_SYSTEM.md) explains layout, focus and visual effects. [Privacy](../PRIVACY.md) covers location and storage. [Roadmap](ROADMAP.md) tracks remaining work.

**QHWORK** created and maintains RAYN Weather. See [project provenance](../PROVENANCE.md), the [MIT license](../LICENSE) and [third-party notices](../NOTICE.md).
