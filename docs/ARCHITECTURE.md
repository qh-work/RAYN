# RAYN architecture

Both clients contact weather providers directly. They share data conventions and [interaction patterns](DESIGN_SYSTEM.md). Each owns its requests, presentation state and renderer.

## Where to make a change

| Responsibility | tvOS under `RAYN/` | Browser under `Web/src/` |
| --- | --- | --- |
| Lifecycle, routing and composition | `RAYNApp.swift`, `App/AppState.swift`, `App/BroadcastNavigator.swift` | `app.js`, `navigation.js`, `panels.js` |
| Place selection and persistence | `App/LocationSearch.swift`, `App/SettingsStore.swift`, `Services/LocationService.swift` | `panels.js`, `preferences.js` |
| Requests and deadlines | `App/WeatherSession.swift`, `Services/RefreshCoordinator.swift` | `session.js` |
| Provider translation | `Services/ProviderContracts.swift`, `Services/ProviderConfiguration.swift` and provider files | `weather.js`, `alerts.js`, `radar.js` |
| Forecast windows and labels | `Models/WeatherPresentation.swift`, `Models/HomeForecast.swift`, `Shared/DateFormatting.swift` | `snapshot.js`, `format.js`, `home.js`, `forecast.js` |
| Hourly data for a selected date | `Models/WeatherModels.swift`, `Features/Broadcast/DayHoursView.swift` | `day-chart.js` |
| Local geographic data | `Models/WeatherAtlas.swift`, `Features/Broadcast/HomeWeatherMap.swift` | `atlas.js`, `atlas-data.js` |
| Screens and sky | `Features/Broadcast/`, `VisualEffects/`, `Models/LunarEphemeris.swift` | `air.js`, `sky.js`, `ephemeris.js`, `atmosphere.js` |

## One selected place

On tvOS, `AppState` connects the weather session, navigator, search and settings. `WeatherSession` owns the selected place, current `WeatherSnapshot`, source failures, deadlines and tasks on the main actor. `RefreshCoordinator` is stateless. It validates the request and returns a source-specific `WeatherUpdate`. Merging each update into the latest snapshot prevents a slow air response from overwriting a newer forecast.

Each source has at most one active task. A city change cancels old tasks and clears their deadlines. Check both cancellation and selection on completion. A viewer can return to the same city while its first request is still in flight.

Backgrounding cancels work. On return, tvOS rechecks location authorization, discards an overdue forecast and expires due supplements. A transient inactive state during a permission prompt leaves the location request intact.

The browser uses an `AbortController` per job and a generation number per selection. The session stores early supplements in `extra` and merges them when the forecast arrives. The visibility handler in `app.js` suspends the minute timer while hidden and checks deadlines on return. A network recovery in the background requests one refresh on return. An in-flight failure consumes at most one queued retry. Clock ticks preserve unchanged home cards and the active daily chart input. History records the selected instant, a per-document random identifier and the current selection generation. Back and Forward look up the time in the new forecast window only for the same visit. A city change or reload invalidates that selection without saving a search string or coordinates to history.

## Refresh and failure behavior

Both clients check [refresh deadlines](DATA_SOURCES.md#when-the-clients-refresh) once a minute while active. A manual refresh can bypass a deadline. Radar and marine requests begin on entry to Radar and Astronomy, respectively.

- **tvOS** requests the forecast first. Once it succeeds, the session starts queued requests for air quality, alerts and any product the viewer opened while waiting. Failures retry after 2, 5 and then 15 minutes.
- **Web** starts forecast, air and alert jobs together. Failed session jobs retry after 2 minutes.

### What stays visible

- A failed tvOS forecast clears the snapshot and cancels pending supplements. Recovery starts with a new forecast. An air, radar or marine failure clears only that product.
- A browser refresh failure can leave the previous reading visible with its status and timestamp. When a viewer returns to a city, the tab can reuse one of six recent forecasts up to two hours old. The cache excludes device fixes, supplements and alerts. When the active observation exceeds the same age limit, the client shows its original date and reading in place of the forecast. Air and marine data expire independently.
- An unsupported alert region, a failed check and a successful check with no warnings have different meanings. The NWS adapter requires explicit US country information. On tvOS, the latest supported alert check takes precedence across the forecast and NWS feeds. A failed check preserves unexpired warnings.

## Provider and storage boundaries

`RAYNProviderConfiguration` assembles `WeatherProviderSuite` and a separate location search provider. Open-Meteo supplies the default forecast, air quality, marine data and geocoding. The optional `RAYN_WEATHERKIT` build requires the WeatherKit capability and signing. Keep provider decoding, coverage, unit conversion and attribution in the adapter. Inject `HTTPClient` or a browser `fetcher` for tests. See [Data sources](DATA_SOURCES.md).

- Store instants as Swift `Date` or Unix seconds in JavaScript. Use the forecast time zone for calendar days and labels. Step through hourly observations by absolute time, including both occurrences of a repeated hour.
- The Open-Meteo adapters return temperature in °C, wind in km/h, visibility in km, precipitation in mm and snowfall in cm. Preserve missing UV values, pollutant samples and solar events as gaps.
- `updatedAt` identifies the observation. `fetchedAt` records receipt. For forecast, air and marine data, reject observations older than two hours or more than five minutes ahead at receipt.
- Persist preferences and manually saved places in `UserDefaults` or `localStorage`. Both clients round device coordinates to two decimal places and keep them out of those stores. tvOS can fall back to the saved selection after location failure. The web client opens a requested preset, the last saved place or Shanghai by default.

## Forecast windows

Store hourly timestamps once per response. The Open-Meteo adapters validate a contiguous window starting at the effective observation hour and retain the extra hours for the ten local dates. The daily records reference only readings from their civil date. When optional data is missing, the day view either breaks the path at the gap or shows the daily summary alone. Older records without per-day hours still open.

Map each position to its actual instant. A repeated clock label needs an offset when spoken. In the web chart, switching dates attempts to keep the selected local clock time. Live refreshes preserve the instant of a selected point while it remains in view. The air-quality forecast advances by real hours on its original time grid. Displayed observation values keep their own timestamp.

The [atlas build](../Scripts/Atlas/README.md) writes the same local bytes to the app catalog and a lazily imported browser module. Clear the weather label when the selected city's forecast becomes unavailable. The home map never requests readings for neighboring names.

## Radar

`RadarPlayback` separates the requested frame from the displayed observation. `RadarScene` owns controls and timeouts, `RadarTileMapView` hands off MapKit drawing, and `RadarTileStore` coordinates cancellation, request pacing and compressed tile caching. The browser mounts and disposes `radar.js` independently. Preserve the displayed timestamp while replacement imagery loads. An untouched paused view follows the newest mosaic. A viewer who selected a frame keeps the original target time as new catalogs arrive. Repeatedly rounding the target to the latest sampled frame would make it drift. Distinguish missing coverage from a dry observation. Use `RAYNPerformance` signposts to time scene and radar changes without recording locations or readings.

## Verification

Run `bash Scripts/validate-core.sh` for the Swift model, service and session checks. Add `--live` for network checks. On macOS, `--tvos-typecheck` checks the core sources and MapKit component against the tvOS SDK. Build the full SwiftUI target in Xcode and check focus and live map tiles on Apple TV hardware. Simulator builds show a map placeholder by default. A Debug build can opt into live tiles with `RAYN_SIMULATOR_RADAR=1`.

The [Debug UI runner](../RAYNUITests/RAYNUITests.swift) explicitly opts into [local test providers](../RAYN/App/UITestWeather.swift). Its controls work without credentials or live data. The normal app, manual screenshots and Release build retain real providers. `bash Scripts/verify-mac.command --ui` checks the result bundle and rejects skipped tests.

Run `npm --prefix Web test` with Node 20 or later. The normal standalone build still requests live data. Supplying timestamped observations to `Web/tools/standalone.js` creates a separate, labelled offline preview with its own clock and no preference writes.
