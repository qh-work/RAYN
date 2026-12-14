# Notices and attribution

Copyright (c) 2026 QHWORK. RAYN Weather's original code and assets are distributed under the [MIT License](LICENSE) unless a file states otherwise. Keep the copyright and permission notice with copies or substantial portions of the software.

Third-party data, images, fonts, maps, names and marks retain their own terms. This applies to Apple TV, Windows, Android, the website, standalone HTML files and any recordings you redistribute. Check the providers' current terms before publishing a build. See [Data sources and coverage](docs/DATA_SOURCES.md) for how the apps use each source.

## Weather, air quality, marine data and places

**Weather data by [Open-Meteo](https://open-meteo.com/)** under [Creative Commons Attribution 4.0 International](https://creativecommons.org/licenses/by/4.0/). [Open-Meteo's attribution guidance](https://open-meteo.com/en/licence) requires a link to Open-Meteo next to displays of its data. RAYN aligns time series, converts units and local times, rounds readings and generates summaries, graphs and weather effects. Keep the source and licence links and identify changes if you redistribute the data or a snapshot.

- **Forecasts.** [Open-Meteo's forecast service](https://open-meteo.com/en/docs) selects weather models by location. See its [source licences](https://open-meteo.com/en/licence) for the contributing weather services.
- **Air quality.** [CAMS ENSEMBLE](https://atmosphere.copernicus.eu/) via [Open-Meteo](https://open-meteo.com/en/docs/air-quality-api). The Copernicus Atmosphere Monitoring Service supplies European and global air quality products. Open-Meteo's documentation lists the contributing institutions and their recommended citation.
- **Marine conditions.** [Open-Meteo Marine](https://open-meteo.com/en/docs/marine-weather-api) combines models according to coverage. Météo-France MFWAM waves, SMOC currents and tides, and sea surface temperature are generated using E.U. Copernicus Marine Service Information ([waves](https://doi.org/10.48670/moi-00017), [ocean physics](https://doi.org/10.48670/moi-00016)). Other listed sources include ECMWF WAM, NOAA/NCEP GFS Wave and German Weather Service (DWD) EWAM and GWAM. The service also credits [Copernicus Climate Change Service information](https://doi.org/10.24381/cds.adbb2d47) for ERA5 ocean reanalysis.
- **On-device directory.** Names, division codes and representative coordinates adapted from [Wikidata](https://www.wikidata.org/wiki/Wikidata:Licensing) under [CC0](https://creativecommons.org/publicdomain/zero/1.0/). See the [snapshot and data preparation notes](Scripts/Places/README.md).
- **Online suggestions.** [Wikidata](https://www.wikidata.org/wiki/Wikidata:Licensing) and the [Research Organization Registry](https://ror.org/) provide public identifiers, institution names and associated cities under CC0.
- **Online city search.** [Open-Meteo Geocoding](https://open-meteo.com/en/docs/geocoding-api) uses place data from [GeoNames](https://www.geonames.org/) under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).

The [free Open-Meteo API terms](https://open-meteo.com/en/terms) restrict access to non-commercial use below 10,000 calls per day, 5,000 per hour and 600 per minute. These service limits are separate from the data licence. Commercial deployments, including ad-supported or subscription products, need an appropriate service plan or another authorized provider.

## Windows distribution

The native Windows binary embeds [notices and attribution](Windows/res/notices.txt) for RAYN, nlohmann/json, MinGW-w64 and the GCC runtime exception. The build uses system drawing, networking and XML libraries.

## Radar, warnings and maps

- **China Meteorological Administration.** The [WMO authority record](https://alertingauthority.wmo.int/authorities.php?recId=30) identifies the provider. RAYN uses the [public CAP directory](https://alert-feed-worldweather-org.s3.amazonaws.com/cn-cma-xx/rss.xml) for on-demand consultation of the original messages. The feed marks its directory as public domain. Preserve the original agency text, identity, timestamps, updates and cancellation notices. Review [CMA rules on weather forecasts and warnings](https://www.cma.gov.cn/gzk/202005/t20200528_1694399.html), including sourcing and timeliness requirements, before offering a redistribution service. This project has no official endorsement or guaranteed alert coverage.

- **NOAA / National Weather Service.** RAYN displays NWS alert text, radar reflectivity images and legends. These US government materials are in the public domain unless otherwise marked and are excluded from the project's copyright claim. Preserve agency identification and timestamps. RAYN's maps, overlays and summaries are independent presentations. Follow the [NWS use and attribution guidance](https://www.weather.gov/disclaimer).
- **[Weather data by RainViewer](https://www.rainviewer.com/).** RainViewer requires a visible credit with a link to its site in the app or website. The [public API](https://www.rainviewer.com/api.html) targets personal, educational and small community projects and offers no service-level guarantee. Check with RainViewer before commercial integration or high-volume use.
- **Home maps.** Made with [Natural Earth](https://www.naturalearthdata.com/about/terms-of-use/). Both clients draw the public-domain land, water, roads, built-up areas and place names from a [shared vector archive](Scripts/Atlas/README.md). Weather readings and any radar overlay retain their respective provider credits.
- **Live web radar base map.** © [OpenStreetMap contributors](https://www.openstreetmap.org/copyright). The database is available under the [Open Database License](https://opendatacommons.org/licenses/odbl/1-0/). Keep visible attribution and follow the [standard tile usage policy](https://operations.osmfoundation.org/policies/tiles/), including its restrictions on bulk downloading and offline use.
- **Offline preview.** The New York replay pairs public-domain NOAA/NWS radar imagery with a coastline derived from [Natural Earth](https://www.naturalearthdata.com/about/terms-of-use/) public-domain map data. The preview contains no OpenStreetMap or RainViewer tiles. Its weather data retains the Open-Meteo and upstream credits above.

## Bundled assets and reference data

- **Moon.** NASA Goddard Space Flight Center, LRO / LOLA / LROC, [*Full Moon*](https://images.nasa.gov/details/GSFC_20171208_Archive_e000868). Both clients shade this visualization to show an estimated phase. Follow [NASA's images and media usage guidelines](https://www.nasa.gov/nasa-brand-center/images-and-media/). NASA retains protections for its names, insignia and identifiers.
- **Lunar test data.** The US Naval Observatory, Astronomical Applications Department, supplies the [2026 primary lunar phases](https://aa.usno.navy.mil/api/moon/phases/year?year=2026) used by the offline tests.
- **Inter.** Copyright 2016 The Inter Project Authors ([rsms/inter](https://github.com/rsms/inter)). The web font is distributed under the [SIL Open Font License 1.1](Web/assets/Inter-OFL.txt). Include its full copyright and licence text when redistributing the font. The standalone HTML builder embeds a copy.

[Project provenance](PROVENANCE.md) records the source files and checksums.

## Apple services, trademarks and affiliation

Apple TV uses Apple Maps through MapKit and SF Symbols supplied by the operating system. Apple's agreements govern these resources. Distributors enabling [WeatherKit](https://developer.apple.com/weatherkit/) must supply an authorized App ID and meet Apple's attribution, trademark and service requirements.

Apple, Apple TV, tvOS, WeatherKit, Apple Weather, MapKit, SwiftUI, Xcode and SF Symbols are trademarks or services of Apple Inc. Other names belong to their respective owners.

RAYN Weather is an independent open-source project. No affiliation, sponsorship or endorsement by Apple, Open-Meteo, RainViewer, NASA, NOAA, the US Naval Observatory or any other data provider is implied.

## Safety

Forecasts, model estimates, alerts and radar imagery can be delayed, unavailable, incomplete or inaccurate. RAYN Weather is an informational display. Never rely on it alone for emergency response, aviation, marine navigation, severe-weather safety or other safety-critical decisions. Follow official local authorities and warning services.
