# Physical Apple TV release checklist

**Pending for this revision.** Record the commit, app version and build, Xcode and tvOS versions, TV model, display mode, test date and skips. Keep signing details, device IDs and personal locations private.

## Build and launch

- [ ] Follow the [installation guide](INSTALLATION.md). Run `python3 Scripts/Atlas/generate.py --check` from a clean checkout and record the map archive digest. Then run `bash Scripts/verify-mac.command --release --ui --live`.
- [ ] Review `Unit.xcresult` and `UI.xcresult`. Expect 36 offline UI tests, including separate Far checks in all nine languages. Record actual passes, failures and skips. A skipped UI test fails verification. Keep synthetic **UI TEST** attachments separate from live device captures.
- [ ] Pair the TV and choose your signing team in Xcode. Select the **RAYN** scheme, set **Edit Scheme → Run → Info → Build Configuration** to **Release** and run on the TV. The script builds Release unsigned.
- [ ] On the tvOS Home Screen, inspect the [three-layer icon](../Scripts/Artwork/README.md) at rest and in focus. Move RAYN to the top row and check that the static Top Shelf image keeps the cloud, sun, rain and lettering visible at standard and wide crops.
- [ ] On first launch, confirm the city picker appears before any location prompt. Deny location with no saved city and verify that the app offers search and explains the permission issue. Re-enable permission in tvOS Settings and return to RAYN. Search and relaunch. Test opting in, denial with and without a saved city, switching back to manual selection and upgrading with saved preferences.
- [ ] Switch time zones, disconnect, reconnect and resume from the tvOS Home Screen. Verify city, local time, units, footer freshness and attribution. Check cold-start errors and stale readings after refresh failure. Never show a different city's data.

## Siri Remote and forecast

- [ ] Start on the upper-left city switcher. Check the centered city name against the selected city. Reach radar, astronomy and settings across the top. Move down to the central temperature, then to the hourly heading and time slots. Moving focus must never open a page.
- [ ] Move right from the hourly heading to the map. Confirm the map shows one temperature for the selected city, with geographic labels around it. Check day and night styling. The bundled map should remain visible if the connection drops after the weather loads. Select it to open live radar.
- [ ] Select a future hour and check the 24-hour page opens at that time. Verify the slots around sunrise or sunset. Today's event opens Astronomy. Tomorrow's opens the matching daily detail.
- [ ] Move down from Now in the hourly strip to the lower-left daily heading. Select a preview date, advance past the last preview and close. Focus should return to the last visible date. From the heading, open the 10-day page and test all dates and both endpoints.
- [ ] From a day's details, open its hourly chart. Check initial focus near the current hour today and local noon on a future date. Move across the chart, including missing or repeated hours where available. Readings should follow focus and stay on the selected date. Test both the on-screen back button and the remote. Focus returns to the chart entry, then to the original day. Hide the hourly scene and confirm the entry disappears.
- [ ] Open air quality, then check the four cards below the air and map panels. UV, wind and humidity open conditions and should regain focus on dismissal. The solar card opens Astronomy.
- [ ] Enter Current Conditions. Move down through the four rows of measurements to weather advisories and back up. The focused row should stay visible without covering the fixed heading. Move left to Official Alerts.
- [ ] Open official alerts and check warnings that can replace the hourly heading. Distinguish unsupported coverage, failed requests and a successful check with no active alerts.
- [ ] Open Sun and Moon, navigate both calendar weeks and use Back and Close. Check phase illumination, local midnight, missing rise or set times, and marine coverage inland and on the coast.
- [ ] Reorder and hide primary scenes. Keep one visible. Check for inactive focus stops and verify the header offers air quality and alerts with Now hidden. Test automatic rotation, pause and settings.
- [ ] Back (Menu on older remotes) closes one overlay at a time, returns a secondary page to the app's home page, then exits to tvOS. With Now hidden, the first visible primary page is home.

## Picture and accessibility

- [ ] From the sofa, check 1080p and 4K on a bright TV and a projector. Inspect long names, negative temperatures, both unit systems, focus outlines and footer edges. Check readability against day, night, rain, fog and snow.
- [ ] With complete data, check the table below. Count Now and solar events as slots. Look for clipping or overlap at the top corners, between the city and temperature, across the hourly strip, and along the lower cards. Read the date and clock in the selected city's time zone.
- [ ] Check VoiceOver, Increase Contrast, Reduce Transparency, system and in-app Reduce Motion, flash limits and night dimming. Verify AQI and alerts are understandable without color. Scroll **Settings → About & Attribution → Privacy Policy** before selecting a city.

| Viewing distance | 24-hour clock | 12-hour clock | Preview days |
| --- | ---: | ---: | ---: |
| Near | 12 slots | 10 slots | 6 |
| Standard | 11 slots | 10 slots | 6 |
| Far | 9 slots | 8 slots | 5 |

## Radar and A12 performance

- [ ] On Apple TV 4K (2nd generation, A12), repeat **24 Hours → 10-Day Forecast → Precipitation Radar → 10-Day Forecast** at least ten times. Record cold and warm Instruments traces with `Scene Transition`, `Weather Refresh`, `Radar Map Ready` and `Radar Frame Presented` signposts.
- [ ] Confirm MapKit starts after the outgoing scene clears. Watch for unintended air-quality flashes, lost input and sustained memory growth during repeated loops and slow connections.
- [ ] Check a contiguous US city and a RainViewer region. Match timestamps to visible frames through loading, stepping, Play/Pause, retries and city changes. Verify Reduce Motion stops autoplay. Separate provider delays from rendering hitches.

## Before publishing

- [ ] Review public-city captures for privacy, attribution, time and loading errors. Keep raw traces and logs private.
- [ ] Complete the [open-source checklist](OPEN_SOURCE_CHECKLIST.md) and record outstanding hardware and provider checks.
