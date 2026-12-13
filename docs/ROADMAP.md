# RAYN Weather Roadmap

RAYN Weather aims to become a dependable, provider-neutral weather experience for the largest screen in the home. Dates below identify implementation records. Items move only after they work with live data, pass focus and accessibility checks, and remain responsive on Apple TV 4K (2nd generation, A12).

## What is available now

Version 1.3 is a source candidate. The [build 11 record](CHANGE_RECORDS/2026-12-14-forecast-and-web.md) separates completed checks from remaining Apple SDK and device acceptance. The [August record](CHANGE_RECORDS/2026-08-30-1.3-candidate.md) covers the previous revision.

- Native SwiftUI application targeting tvOS 27 with nine interface languages.
- [Simplified Chinese web app](../Web/README.md) for desktops, tablets and phones, with a standalone HTML build.
- Local day and night maps, weather-driven skies, full-day hourly charts and an independent offline UI test mode.
- Current, hourly, and 10-day forecasts backed by live provider responses.
- Selectable 10-day rows with a dedicated detail view for every available day.
- Weather-driven animated scenes for clear, cloudy, rainy, snowy, foggy, hazy, icy, and storm conditions.
- Precipitation radar playback with deferred MapKit creation, cancellation, bounded in-memory tile caching, and frame handoff safeguards.
- Air-quality, sunlight, moon-phase, and conditional marine views.
- Selectable Sun and Moon details with a 24-hour solar path, 10-day daylight trend, realistic lunar illumination, and a 14-day lunar calendar.
- City search and optional device location on first launch, saved locations, scene visibility controls, reduced motion and opt-in automatic rotation.
- Remote-configurable scene order plus high-contrast and Reduce Transparency material adaptations.
- Independent forecast, air-quality, radar, marine, and location-search provider boundaries.
- Unit tests, remote-navigation UI tests, privacy documentation, provider attribution, and a public CI workflow.

## Delivery record — 2026-08-17

The following near-term items are now implemented and covered by the change record linked below:

- [x] Solar elevation, azimuth, golden-hour boundaries, and the existing provider-backed daylight timeline.
- [x] Lunar illumination, phase age, upcoming phase milestone, seven-day phase strip, and WeatherKit moonrise/moonset when supplied.
- [x] Visible severe-condition notices plus a separate presentation path for provider-supplied official alerts.
- [x] Separate provider/model update time and app response-check time for forecast, air-quality, marine, and WeatherKit data.

The implementation deliberately does not infer moonrise/moonset for Open-Meteo, does not call condition-derived notices official warnings, and does not turn an app check time into a claim that the source data itself is current. See [`docs/CHANGE_RECORDS/2026-08-17-astronomy-advisories-freshness.md`](CHANGE_RECORDS/2026-08-17-astronomy-advisories-freshness.md).

## Delivery record — 2026-08-19

The 1.2 visual and maintainability pass delivered several items ahead of their original roadmap position:

- [x] Split the former all-in-one scene implementation into six focused feature modules.
- [x] Added privacy-safe signposts for scene transitions, refreshes, radar-map readiness, and frame presentation; physical A12 baselines remain a release check.
- [x] Added scene ordering in Settings with migration for existing installations.
- [x] Added interactive Sun and Moon details, a 10-day daylight trend, and a focusable 14-day phase calendar.
- [x] Reworked current weather, hourly forecast, and air quality for balanced 4K composition and remote focus.
- [x] Added Reduce Transparency and increased-contrast material behavior.
- [x] Preserved localization parity across all nine supported interface locales.
- [x] Published refreshed 1920 × 1080 screenshots using public Beijing coordinates and live provider responses.

See [`docs/CHANGE_RECORDS/2026-08-19-macos-weather-polish.md`](CHANGE_RECORDS/2026-08-19-macos-weather-polish.md) for verification evidence and remaining limits.

## Near term — solidify the 1.x foundation

### 1.3 candidate · build 11

- [x] Separate request lifetimes, local forecast windows and provider adapters. Preserve the selected observation during radar refresh.
- [x] Add weather, map, air and astronomy views to the browser. Validate keyboard, touch, narrow screen, stale-data and retry behavior.
- [x] Add local atlas decoding, layered tvOS artwork and scripted simulator checks. Keep normal launches independent of offline test providers.
- [x] Exercise live Open-Meteo, NWS, NOAA and RainViewer paths on public locations.
- [ ] Build the current revision against the Apple SDK. Run bundled localization checks, native unit tests and the Siri Remote suite. Check the optional signed WeatherKit variant separately.
- [ ] Check cold and warm launches, prolonged radar playback, VoiceOver, overscan and focus handoffs on 1080p and 4K displays, including A12 hardware.
- [ ] Capture current simulator and hardware media. Check attribution and redistribution terms before publication.
- [ ] Confirm CI and install the same signed revision on hardware before declaring a release.

### Performance and reliability

- Establish repeatable physical-A12 baselines for scene transition time, main-thread stalls, memory pressure, radar tile latency, and dropped frames using the signposts now in the app.
- Expand cancellation and request-coalescing tests for slow or rapidly changing radar connections.
- Add graceful retry controls and clearer no-coverage states without presenting cached or invented weather as current data.
- Continue splitting the largest astronomy and radar implementation details only where the resulting boundary is independently testable.

### Interaction and accessibility

- Complete a VoiceOver pass for navigation, weather values, radar status, and daily details.
- Verify high-contrast, reduce-transparency, reduce-motion, and overscan behavior across televisions and projectors.
- Add focus-path regression tests for every scene and for returning from nested detail views.
- Refine text and icon scaling using viewing-distance-aware layout rules rather than fixed enlargement.

### Weather detail

- Add provider-specific solar precision metadata and test the calculated position against a reference implementation before changing the current approximation.
- Compare provider-supplied moonrise and moonset events at high latitudes and around civil-date changes.
- Keep marine information compact and conditional, with better explanation of coastal coverage and unavailable values.
- Expand severe-condition messaging to providers that supply authoritative regional alerts, with jurisdiction and expiration metadata.

### Open-source readiness

- Maintain localization parity across the nine supported interface locales as new features land.
- Publish provider conformance tests and a sample adapter that can be implemented without changing views.
- Add screenshot comparison checks for core layouts alongside the physical-device release checklist.
- Improve contributor documentation for Xcode signing, WeatherKit capability setup, and data-attribution review.

## Mid term — RAYN Weather 2

- Ship a production-ready WeatherKit adapter path with required Apple attribution and a clear bring-your-own-Apple-Developer configuration.
- Add alternative, properly licensed radar adapters, with regional coverage and update-frequency metadata exposed through the common radar contract.
- Extend the existing official alert support to other regions with verifiable, licensed sources.
- Explore per-place refresh indicators while keeping saved-city navigation responsive.
- Add a small set of legibility-tested visual modes without disconnecting visuals from real weather conditions. Scene ordering shipped in 1.2.
- Introduce provider comparison diagnostics for maintainers. RAYN Weather will not silently blend conflicting sources or label estimates as observations.

## Longer-term exploration

- Share the provider and model layer with companion Apple-platform clients while keeping the television experience purpose-built.
- Establish a community-maintained provider registry with licensing, attribution, region, freshness, and conformance metadata.
- Explore privacy-preserving settings sync only if it can remain optional and does not require a RAYN Weather account.
- Evaluate public TestFlight or App Store distribution after data licensing, operational ownership, accessibility, and physical-device reliability are ready.

## Explicit non-goals

- Scraping services without permission or bypassing provider terms.
- Fabricating weather, radar, marine values, or AI-written observations when live data is missing.
- Turning the app into an embedded web page or advertising surface.
- Optimizing only for the newest Apple TV while regressing A12 hardware.
- Copying Apple artwork, private frameworks, or proprietary Weather app assets.

## Good first contributions

- Add tests for weather-code edge cases and missing provider fields.
- Improve English localization and accessibility labels.
- Document a new provider proposal, including license, attribution, region, freshness, and rate limits.
- Reproduce and measure a focus or performance issue on physical Apple TV hardware.
- Review layouts on different display sizes and submit screenshots with the viewing setup documented.

Before starting a larger item, open an issue so the data contract, licensing, focus behavior, and A12 performance impact can be agreed on first.
