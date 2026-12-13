# RAYN Weather media

## Build 11 web client

These images come from the running web client using public city coordinates and live weather responses. The phone and tablet examples use responsive browser viewports. The readings reflect the capture time and can change when refreshed.

| Shanghai · night | New York · day |
| --- | --- |
| ![Current conditions and rain in Shanghai](web/shanghai.jpg) | ![Daytime forecast and local map around New York](web/new-york.jpg) |
| ![Hourly chart](web/hours.jpg) | ![Daily forecast inspector](web/day.jpg) |
| ![Air quality and pollutant trends](web/air.jpg) | ![Daylight, moon phase and marine readings](web/astronomy.jpg) |

[Phone layout](web/phone.jpg) · [Tablet layout](web/tablet.jpg) · [Web setup](../../Web/README.md)

## Earlier tvOS captures

The walkthrough and gallery below document an earlier native build. Use [the current hardware checklist](../PHYSICAL_DEVICE_RELEASE_CHECKLIST.md) for build 11. These older images were captured with public locations, Beijing for the general scenes and New York City for radar and the walkthrough.

### Walkthrough

[Watch the 34-second tvOS 27 walkthrough](RAYN-tvOS27-demo.mp4)

The walkthrough was recorded from the tvOS 27 simulator at 1920 × 1080. The radar scene uses the same live RainViewer tile renderer as hardware. The separate radar screenshot below was captured on an Apple TV 4K (2nd generation, A12) to confirm the hardware path.

### Screenshots

| Current conditions | 24-hour forecast |
| --- | --- |
| ![Current conditions in Beijing](screenshots/01-current-weather.png) | ![24-hour forecast in Beijing](screenshots/02-hourly-forecast.png) |

| 10-day forecast | Live radar on A12 Apple TV |
| --- | --- |
| ![10-day forecast in Beijing](screenshots/03-ten-day-forecast.png) | ![Live radar around New York City](screenshots/04-radar-new-york.png) |

| Air quality | Sun, moon, and conditional marine detail |
| --- | --- |
| ![Air quality in Beijing](screenshots/05-air-quality.png) | ![Sun and moon detail in Beijing](screenshots/06-sun-and-moon.png) |

| Solar path detail | Lunar phase detail |
| --- | --- |
| ![High 24-hour solar path and ten-day daylight trend in Beijing](screenshots/07-sun-detail.png) | ![Realistic lunar illumination and fourteen-day phase calendar in Beijing](screenshots/08-moon-detail.png) |

| Direct city switcher |
| --- |
| ![Current location and saved-city switcher](screenshots/09-city-switcher.png) |

The Debug-only `RAYN_CAPTURE_LOCATION` hook accepts `beijing`, `shanghai`, `new-york`, `shenzhen`, `london`, or `vancouver`. It changes coordinates for reproducible capture but continues to request live weather. Release builds ignore the hook, and normal startup remains current-location first.

The Debug-only `RAYN_CAPTURE_FAVORITES` hook accepts a comma-separated list of the same public city names. It prepares a deterministic city-switcher capture without changing the live provider path. Release builds ignore it.

The Debug-only `RAYN_ASTRONOMY_DETAIL` value can be `sun` or `moon` when maintainers need deterministic detail-view screenshots. It changes only the initially visible panel and never changes weather values or release behavior.

For simulator video capture, `RAYN_SIMULATOR_RADAR=1` opts the Debug build into the same live radar tile renderer used on Apple TV hardware. The simulator continues to show its deterministic unavailable state by default.

Files may be reused when describing or reviewing RAYN Weather, provided the project is identified accurately. Apple, tvOS, and third-party service trademarks remain the property of their owners.
