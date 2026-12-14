# Data sources and coverage

Apple TV, Windows, Android and web clients request weather directly. The browser uses a shared index for mainland China bulletin lookups. The dedicated [Windows guide](../Windows/README.md) describes the desktop feature set. The optional [WeatherKit build](#weatherkit-on-apple-tv) changes the tvOS forecast provider. The [offline web preview](#demos-and-test-data) shows a timestamped snapshot.

See [Notices and attribution](../NOTICE.md) for usage rights, [Privacy](../PRIVACY.md) for the data sent with requests and [Project provenance](../PROVENANCE.md) for the bundled assets.

## Reading the display

| Feature | Source | How to interpret it |
| --- | --- | --- |
| On-device search | [Wikidata, CC0](../Scripts/Places/README.md) | 3,188 city and county-level points plus 84 local streets, towns and townships. Representative coordinates may share a forecast grid. |
| Additional suggestions | [Wikidata](https://www.wikidata.org/) and [ROR](https://ror.org/) (CC0) | Public IDs link an institution to its listed city. Coverage varies. A specific campus may be elsewhere. |
| Online place search | [Open-Meteo Geocoding](https://open-meteo.com/en/docs/geocoding-api) using [GeoNames](https://www.geonames.org/) | Some common city names use alternate spellings and country filters. Check the region when cities share a name. |
| Current conditions, hourly and ten-day forecasts | [Open-Meteo Forecast](https://open-meteo.com/en/docs) | These are weather model estimates for a grid near the selected point. Conditions at a particular station or address can differ. |
| Air quality | [Open-Meteo Air Quality](https://open-meteo.com/en/docs/air-quality-api) using [Copernicus Atmosphere Monitoring Service](https://atmosphere.copernicus.eu/) data | The six bands use the **European AQI** even for cities in China and the US. Local authorities may use other scales. The index is unitless. The six pollutant concentrations are model estimates in µg/m³. |
| Marine conditions | [Open-Meteo Marine](https://open-meteo.com/en/docs/marine-weather-api) | Wave height, direction and period, wind waves, swell, surface temperature, currents and sea level depend on the available sea grid. Coverage varies even along the coast. |
| Clothing | Local estimates from the forecast | Apparent temperature is preferred, then actual temperature. Four thresholds at 8, 16, 24 and 29 °C define five clothing bands. Wind, rain, snow, UV and large temperature swings can affect advice. |
| Weather risks | Local evaluation of the current conditions and next six hours | The model can suggest risks even if official reports are unavailable. An absence of triggers does not rule out hazards. |
| Mainland China bulletins | [CMA via the public international CAP feed](https://alert-feed-worldweather-org.s3.amazonaws.com/cn-cma-xx/rss.xml) | On demand for a known administrative area. A limited recent list is independent of current warning status. |
| US alerts | [US National Weather Service API](https://www.weather.gov/documentation/services-web-api) | The default service checks active alerts for recognized US locations. A failed check, an unsupported location and a successful check with no active alerts are distinct states. |
| Home map | [Natural Earth](https://www.naturalearthdata.com/) geography and the selected city's forecast | Only the central marker shows a temperature. Nearby place names are landmarks. Without a radar timestamp, the map shows no precipitation data. |
| Precipitation radar | [NOAA OpenGeo](https://opengeo.ncep.noaa.gov/geoserver/www/index.html) or [RainViewer](https://www.rainviewer.com/api/weather-maps-api.html) | Each frame represents a past radar product. Reflectivity in dBZ cannot by itself tell you the rainfall rate at the ground. A blank area can mean missing coverage. |

**Weather and time.** The data timestamp identifies the provider's reading. The refresh time records when the app received it. Both clients format forecasts in the selected city's time zone and preserve separate hourly instants when a clock change repeats an hour. The live clients reject forecast, air quality and marine readings more than two hours old or more than five minutes ahead of the receipt time. Check the displayed time after a failed refresh. The browser can retain an earlier forecast for the same city.

**Air and sea.** Each client requests extra hours so the visible window can move forward between refreshes. The 24-hour air chart aligns the index and PM₂.₅, PM₁₀, O₃, NO₂, SO₂ and CO by timestamp. Missing concentrations leave gaps. Air quality guidance is general and cannot account for individual health conditions. For marine data, both clients request a sea grid cell at the selected coordinates. If the current wave height is missing, they can use the latest hourly wave value from the previous 60 minutes, keeping its original time. Without either value the marine view has no reading.

**Short-term risk thresholds.** These include WMO codes 95/96/99 for thunderstorms or hail, 56/57/66/67 for freezing precipitation, 65/82 for heavy rain and 75/86 for heavy snow. Additional triggers include gusts at 60 km/h, wind at 50 km/h, temperatures of at least 35 °C or at most −10 °C, and available visibility readings below 1 km. These are app thresholds. Local authorities choose their own criteria.

**Mainland China.** Opening details checks a nationwide RSS directory, generally limited to the latest 1,000 entries. The browser uses a [fixed public metadata endpoint](https://rayn-weather.majesticshortbread16.chatgpt.site/cma/index.xml) because the original RSS lacks browser CORS permission. The [handler](../Web/tools/bulletin-index.mjs) returns identifiers, timestamps and trusted CAP URLs only. Native apps read the feed directly. Each client matches the selected administrative code locally, including applicable parent areas, then checks the CAP geography and status of up to eight candidates. Public messages are limited to the past 24 hours. Updates and withdrawals can supersede earlier messages. Some reports have no expiry. Feeds may lag, omit an area or use older administrative codes. Please verify the latest issue with the [local meteorological authority](https://www.nmc.cn/publish/alarm.html).

**US alerts.** Clients request `/alerts/active` with a point and `status=actual`. They retain the agency's wording and check the effective and expiry times. Tests, cancellations and duplicates are excluded. Browser geolocation supplies coordinates without country metadata. Select a US city by name to enable NWS checks on the web. Forecast summaries and clothing tips are app-generated guidance. For urgent decisions, follow official local warning channels.

## When the clients refresh

Selecting a place starts the forecast. Apple TV waits for the initial forecast before requesting air quality and alerts. The browser can fetch these in parallel. Astronomy can trigger a marine request. Opening radar, including through automatic rotation on Apple TV, can trigger a radar request. The intervals below are normal refresh targets while in use. Navigation, retries, manual refreshes, backgrounding and provider delays affect actual timing.

| Data | Apple TV | Live web |
| --- | --- | --- |
| Forecast | 15 minutes | 15 minutes |
| Air quality and marine conditions | 45 minutes | 30 minutes |
| NWS alerts | 5 minutes | 10 minutes |
| Mainland bulletins | Open details, up to 10 minutes of reuse | Open details, up to 10 minutes of reuse |
| Radar catalogue | 10 minutes | 5 minutes for NOAA, 10 minutes for RainViewer |

The refresh intervals are defined in [RefreshCoordinator.swift](../RAYN/Services/RefreshCoordinator.swift), [AppConfiguration.swift](../RAYN/App/AppConfiguration.swift), [session.js](../Web/src/session.js) and [radar.js](../Web/src/radar.js). Polling cannot deliver emergency push notifications.

## Radar and base maps

**Home map.** [Apple TV](../RAYN/Features/Broadcast/HomeWeatherMap.swift) and the [web app](../Web/src/atlas.js) draw the same [local vector data](../Scripts/Atlas/README.md) in day or night colors. The site loads the map module from its own static files. Both standalone HTML builds embed it. Drawing the map requires no additional location lookup or third-party request.

Apple TV shows the temperature on this map and displays radar in a separate scene. After you open radar in the live web app, the home map can reuse the last successfully displayed frame. Its coordinates must match the selected point exactly and its observation time must be within the past two hours. The card identifies the provider and shows the frame time in the city's time zone.

**Radar replay.** Both clients select a single series of up to 13 advertised frames from the previous two hours. An untouched view follows the latest mosaic. After a manual selection, a refreshed catalogue uses the closest available frame to the original selection. A frame timestamp belongs to the mosaic. Individual radar stations can contribute observations from different moments.

- **Contiguous US.** The regional selector checks both US country metadata and coordinates. It reads the time dimension of NOAA's `conus_bref_qcd` WMS layer, then requests the chosen `TIME` and an EPSG:3857 bounding box. If NOAA cannot supply a usable catalogue, the clients request the entire series from RainViewer. Each replay uses a single provider.
- **Other locations and fallback.** RainViewer supplies historical frames at roughly ten-minute intervals, using the Universal Blue palette. Its [API transition guide](https://www.rainviewer.com/api/transition-faq.html) lists a maximum zoom of 7 and a limit of 100 requests per IP per minute. The tvOS tile loader spaces RainViewer tile starts by 680 ms. The browser spaces RainViewer requests by 700 ms. Both handle rate limiting, but devices on a shared connection can still exceed the limit.
- **Apple TV.** MapKit supplies the base map. [RadarTileStore](../RAYN/Services/RadarTileStore.swift) coalesces tile requests and sets a 32 MiB cost limit on its in-memory cache of compressed images. MapKit rendering uses additional memory. Debug simulator builds require `RAYN_SIMULATOR_RADAR=1` to display live tiles.
- **Web.** Over HTTP or HTTPS the browser loads visible [OpenStreetMap](https://www.openstreetmap.org/copyright) tiles. A local `file:` page or a failed base map uses a latitude/longitude grid. Radar imagery still requires network access in the live build.

Radar availability can change with station outages, maintenance, geography and service limits. There is no dedicated mainland China feed. A regional replacement needs permission to display timestamped imagery, a known projection and a matching legend. [DWD radar products](https://opendata.dwd.de/weather/radar/) are a possible future source for central Europe and would require a separate decoder and mapping layer.

## Astronomy

The forecast provider supplies sunrise, sunset, moonrise, moonset and daylight data where available. Some events do not occur on a given local day. The clients estimate solar position and golden-hour windows locally, using solar elevations of −4° and +6°.

The [Swift](../RAYN/Models/LunarEphemeris.swift) and [JavaScript](../Web/src/ephemeris.js) lunar calculations use a shortened series from Jean Meeus, *Astronomical Algorithms*, chapter 47. They estimate phase, age, illumination and the bright limb's angle. The diagram shades a fixed NASA lunar visualization in a north-up, Earth-centred view. The Moon's apparent orientation from a particular horizon can differ. Use a specialist ephemeris for eclipses or precision observations.

## WeatherKit on Apple TV

1. Enable [WeatherKit](https://developer.apple.com/documentation/weatherkit/) for your own App ID and configure your signing team and provisioning profile.
2. Build with `-xcconfig Config/WeatherKit.example.xcconfig`. The [example configuration](../Config/WeatherKit.example.xcconfig) defines `RAYN_WEATHERKIT` and selects the entitlement. The repository contains no developer keys.
3. Verify the Apple Weather mark, legal link and provider credits in the signed build. [AppleWeatherKitProvider](../RAYN/Services/WeatherKitForecastProvider.swift) requests attribution metadata alongside the forecast and maps the result into RAYN's weather model.

WeatherKit can supply alerts where available. Search, air quality, marine conditions, radar and the separate NWS check retain their own providers and terms. The browser has no WeatherKit integration. [ProviderConfiguration.swift](../RAYN/Services/ProviderConfiguration.swift) controls the tvOS build choices, including a RainViewer-only radar option.

## Demos and test data

- **Apple TV.** Manual Debug captures select public coordinates and request live data. Only the Debug UI test runner combines `RAYN_CAPTURE_LOCATION` with `RAYN_UI_TEST_WEATHER=1` to use [isolated synthetic providers](../RAYN/App/UITestWeather.swift). Weather pages in that mode show **UI TEST**. Release builds exclude those providers and ignore the capture options. The [archived Apple TV screenshots and video](media/README.md) show earlier builds.
- **Web.** The site and `RAYN.html` request live data. [The standalone builder](../Web/tools/standalone.js) can instead package a separately supplied snapshot as `RAYN-Preview.html`. The preview includes home maps for Shanghai, Beijing, New York, London, Paris and Los Angeles. Only New York includes historical NOAA radar. Its home map shows the latest eligible frame at the snapshot time. The preview makes no automatic provider requests and does not check live alerts. The snapshot and generated HTML are outside version control.
- **Tests.** The [2026 US Naval Observatory phase table](../Scripts/Fixtures/usno-phases-2026.json) supplies 50 reference events for offline checks. Neither app reads the table to calculate live lunar phases.

A public-coordinate check on 16 August 2026 returned forecasts and air data for Beijing, Shanghai, New York, Shenzhen, London and Vancouver. Only the tested points in New York, Shenzhen and Vancouver returned marine readings. These historical results describe that check alone. Each request determines current coverage.
