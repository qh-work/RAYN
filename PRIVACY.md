# RAYN Weather privacy policy

Last updated 20 December 2026 · Maintained by [QHWORK](AUTHORS.md)

**You can use RAYN without sharing your device location.** Choose a city by name. Forecasts are requested directly from weather providers. The browser uses a separate public directory for mainland Chinese bulletins, as described below. RAYN has no accounts, ads, analytics or tracking SDKs. The project maintainer receives no copy of your searches, location, saved cities or preferences through the apps.

## Apple TV

- **First launch.** RAYN waits for you to choose a city or enable **Use Current Location** before requesting weather. Upgrades keep your saved setting, which may already be on. A missing or invalid setting defaults to off.
- **City search.** Submitted searches check the on-device directory first. For missing places, the online services listed below can suggest cities and districts. Selecting a result saves the city on this Apple TV and switches RAYN to manual mode.
- **Device location.** When enabled, RAYN requests a single reading from [Apple Location Services](https://www.apple.com/legal/privacy/data/en/location-services/) at launch or when you select this option. It rounds both coordinates to two decimal places before asking [Apple Maps](https://www.apple.com/legal/privacy/data/en/apple-maps/) for a city name and time zone or requesting weather. If positioning fails, RAYN can use a saved city and retry later.
- **Local data.** tvOS preferences hold settings, upgrade flags, saved cities with coordinates and time zones, and the selected city's ID. RAYN keeps weather, device locations and radar tiles in memory. Its weather and search requests use a temporary network session. Local performance diagnostics exclude coordinates, searches and weather values.

To stop using device location, turn off **Settings → Cities & Location → Use Current Location**. You can also revoke permission in Apple TV's Location Services settings. Remove individual cities with the trash button under **Saved Locations**. Deleting the app clears its local preferences.

## Optional QWeather forecasts on Windows and the web

Open-Meteo is the default. If you opt in, RAYN sends the selected coordinates rounded to two decimal places to your QWeather API Host over HTTPS. Your personal API key is sent as a request header to that host. A full refresh uses three requests against your quota. Search, air quality and alerts continue to use their own providers. See [QWeather](https://www.qweather.com/) for the provider’s terms.

Windows reads `RAYN_QWEATHER_HOST` and `RAYN_QWEATHER_API_KEY` from the process environment. User environment variables persist outside RAYN and may be accessible to other programs. Remove both variables and restart the application to opt out. The web app holds this information in page memory only. Switch back to Open-Meteo, reload or close the page to clear it. Do not let your browser save the key.

## Windows

The widget stores window placement, display preferences and the last manually selected place in `%LOCALAPPDATA%\RAYN\weather.json`. It reads device location once on request, rounds to two decimals for weather lookups and keeps it in memory. When local search has no match, pausing while typing starts an online lookup. You can also request one explicitly. Exit from the tray to stop updates. Delete the preferences file while the app is closed to reset it.

## Android

The signed app loads its interface and directory from the APK on the device. A local WebView origin is used for display and preference storage. No OpenAI account, general file access or external website is required to open the app. Live requests, manual choices and favorites work as described for the web client. The app opens attribution links in the system browser only when you choose one.

**Location is optional.** Selecting **使用当前位置** requests approximate location while using the app. The manifest has no precise or background location permission. You can deny the request and select a city, revoke location in Android app settings or clear app storage to remove local preferences and saved places.

## Web

- **Live version.** A new session shows a city specified in an incoming link, the last selected favorite or Shanghai as the shared default. Browsing and choosing a city do not add a location to the URL. The page reads and removes an incoming `city` parameter where the browser permits. An initial link can still appear in the host's request logs, browser history or messages you have already shared. For a neutral link, share the site root.
- **Single HTML file.** The live `RAYN.html` contains the interface, fonts, local maps and place directory. Opening a local copy contacts the weather providers directly. It needs no hosting account. A browser may restrict local file access to storage, the network or geolocation.
- **City search.** Browsing by province and matches in the built-in directory stay on your device. If at least two typed characters have no local match, a brief pause starts an online search using the current text. This can include unfinished queries. The service may be asked about another spelling. No Enter keypress is required.
- **Device location.** Choosing **使用当前位置** (Use Current Location) asks the browser for one reading. RAYN rounds both coordinates to two decimal places before sending requests. Switch cities or close the page to stop reusing that location. Revoke future access in your browser's site permissions.
- **Local data.** RAYN saves only display preferences, up to 50 starred cities with coordinates and time zones, and the selected favorite's ID in browser local storage. Unstar a city to remove it. Close the page and clear its site data and browser cache to remove saved settings, favorites and cached responses.
- **Session memory.** To switch cities quickly, the tab can keep up to six recent city forecasts. This cache excludes device locations. After you open radar, the tab can also keep the last successfully displayed frame and its center coordinates. The home map reuses it only for the same coordinates and only while the observation is at most two hours old. RAYN does not write these caches to local storage.
- **Offline preview.** `RAYN-Preview.html` uses bundled observations and radar images. It searches only the included cities, makes no automatic provider requests, and neither reads nor saves your RAYN preferences. Opening an external link still contacts its destination.

## Which services receive data

All live versions refresh weather while in use. For a city you pick, RAYN uses its published coordinates, which can have more decimal places than a device location. Service operators can see your IP address and the request URL.

**Home maps use local geography.** Apple TV and the standalone HTML files include the map data. The website loads the same data from its own static files, with no coordinates in the map file URLs. Drawing this map requires no additional device location reading or contact with a third-party map or radar service.

| Feature | Recipient and purpose |
| --- | --- |
| Online place search | [Open-Meteo](https://open-meteo.com/en/terms) receives a name or a public GeoNames ID, the language and sometimes a country filter. |
| Additional suggestions | [Wikidata](https://foundation.wikimedia.org/wiki/Policy:Privacy_policy) may receive your search text to find a place or institution. [ROR](https://ror.org/) receives public Wikidata identifiers for institution lookups. Neither directory receives your GPS coordinates. These services can see your IP address. Only the resulting place is used for weather and saved locations. |
| Weather and air quality | Open-Meteo receives coordinates to return forecasts and air quality. Viewing Astronomy or marine conditions can also request sea conditions for that point. |
| Outfit guidance and short-term risks | Computed on the device from the weather data. No profile, new permission or additional location lookup is required. |
| Mainland China bulletins | Opening details for a supported named place fetches the same nationwide index, regardless of location. Windows, Android and Apple TV fetch the public feed directly. Browsers including local HTML request the [project-hosted index](https://rayn-weather.majesticshortbread16.chatgpt.site/cma/index.xml) without credentials, query parameters or a referrer. Matching runs locally. All clients request up to eight original CAP files from the alert hub. Hosts can see the client IP address. File IDs can indicate the region being read. |
| US alerts | RAYN sends coordinates for recognized US locations to the [National Weather Service](https://www.weather.gov/privacy) to check active warnings. The browser supplies no country label with a location reading, so choose a US city by name for alerts. |
| Radar | Opening radar, including through automatic rotation on Apple TV, sends map bounds, tile numbers or center coordinates to [NOAA](https://www.noaa.gov/protecting-your-privacy) for the contiguous US or [RainViewer](https://www.rainviewer.com/privacy.html) elsewhere or as a fallback. |
| Radar base maps | In the radar view, Apple TV uses Apple Maps. The live web app requests visible tiles from [OpenStreetMap](https://osmfoundation.org/wiki/Privacy_Policy) when served over HTTP or HTTPS. |

Apple TV builds configured for [WeatherKit](https://www.apple.com/legal/privacy/data/en/weather/) send forecast coordinates to Apple and request Apple Weather attribution. Other providers may still supply search, air quality, marine conditions, alerts and radar.

## Retention and contact

[Open-Meteo's free API terms](https://open-meteo.com/en/terms) say troubleshooting logs may contain geographic coordinates and are kept for **up to 90 days**. Each service controls its own logs. Clearing local data does not erase requests already sent. For access or deletion requests concerning provider records, contact the operator through its policy above.

For questions about RAYN, contact **QHWORK** through [GitHub Issues](https://github.com/qh-work/RAYN/issues). Issues are public. Ask for a private contact channel before sharing sensitive details. Report security concerns [privately](SECURITY.md).

This policy covers the upstream project. Distributors should review the [data sources](docs/DATA_SOURCES.md) and [tvOS privacy manifest](RAYN/Resources/PrivacyInfo.xcprivacy) and publish disclosures that match their own builds.
