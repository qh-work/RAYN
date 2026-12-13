# RAYN design system

Center the place, temperature, condition and daily high and low in the open sky. Give the digits the most space and raise the degree sign. Use the selected place’s local time and date. Selecting the temperature opens current conditions. Keep the first forecast visible below the reading. Moon phase and the lunar calendar belong in Astronomy.

## Layout references

Apple’s [landscape iPad example](https://www.apple.com.cn/newsroom/2022/10/ipados-16-is-available-today/) pairs a wide hourly strip with a tall map. The [portrait iPad guide](https://support.apple.com/zh-cn/guide/ipad/ipadcb13eaca/ipados) places air quality and instruments beside a column of forecasts. The [iPhone guide](https://support.apple.com/zh-cn/guide/iphone/iph1ac0b35f/ios) stacks hours above days and keeps map and location controls within thumb reach. These references inform the reading order. RAYN draws its own sky, charts and map.

## Home layouts

| Surface | Arrangement |
| --- | --- |
| Apple TV · six columns | Reserve the upper third for the reading and toolbar. Hours span four columns beside a two-column map. Days sit below on the left, air quality in the middle. UV, daylight, wind and humidity complete the screen. |
| Web · six columns from 1000 CSS px | Hours span four columns. The map spans the other two and extends down two rows. Up to ten days run down the left alongside air quality and smaller readings. |
| Web · four columns at 680–999 CSS px | Air quality, wind and UV lead on the left. Hours and days occupy the right half. The map appears below beside visibility and pressure. |
| Web · two columns through 679 CSS px | Hours, days, air quality and the map each span both columns. Smaller readings follow in pairs. Radar and the city list flank the bottom city buttons. With one place, Astronomy replaces the buttons. |

[TV Home](../RAYN/Features/Broadcast/CurrentWeatherScene.swift) uses a 1920 × 1080 reference and roughly 5% outer margins. Use `tvType` for viewing distance and Bold Text. Near, standard and far allow 12, 11 and 9 hourly slots respectively, or 10, 10 and 8 with a 12-hour clock. The daily preview fits six days, five at far distance.

[Web Home](../Web/src/home.js) uses a scrolling [CSS grid](../Web/styles/home.css). The toolbar retains a small reading as the page scrolls. Detail pages enter compact mode separately at widths up to 960 CSS px or aspect ratios of 6∶5 and narrower.

## Reading the forecast

- Start with Now. Insert sunrise and sunset by instant, keeping coincident hours selectable. Web users can switch between temperature, precipitation probability and wind. Temperature mode shows precipitation chances from 20%.
- Prioritize active official alerts, then failed alert checks, local advisories and forecast trends. Require six consecutive hours for a trend. One dry hour between showers cannot establish that rain is ending.
- Share one temperature scale across displayed days. Celsius values determine tint in either unit system. Show today’s marker only for an observation from today. Pair European AQI with its named band. Preserve gaps in pollutant and UV data.
- Only the selected city carries a temperature on the [local map](DATA_SOURCES.md). Nearby names provide orientation. TV loads radar on demand. Web Home can reuse a recent frame for the same location with its timestamp and provider. Missing radar coverage gives no indication of rainfall.

## Inspecting a day

Open a date to see that day's range and weather. Keep the source timestamp for every observation. On Apple TV the date sheet offers a focusable hourly chart when hourly viewing is enabled and readings exist. On the web choose temperature, feels-like temperature, rain probability, wind, UV, humidity, visibility or pressure. A native range control drives the cursor. It supports touch, mouse and keyboard input. An empty hour leaves a visible gap.

The four small web trend lines show the next 24 hourly slots. Values above the curves are observations. Use enough contrast for lows, precipitation percentages and forecasts against the brightest day sky. Test daylight and night independently.

## Icon and Top Shelf

The [SVG sources](../Scripts/Artwork/README.md) keep the sky, sun and cloud with three RAYN rain strokes on separate tvOS layers. The [static Top Shelf artwork](../Scripts/Artwork/TopShelf.svg) has no forecast values or interactive controls. Use Apple’s [app icon](https://developer.apple.com/design/human-interface-guidelines/app-icons) and [Top Shelf](https://developer.apple.com/design/human-interface-guidelines/top-shelf) guidance when reviewing it in the system launcher.

## Focus and navigation

On tvOS the city switcher gets initial focus. Swipes move between controls grouped into focus sections. Select opens the target. The three-point outline grows to five points with Increased Contrast while card geometry stays fixed. Closing a day detail restores the selected row or nearest available date.

Back dismisses details or returns to the configured home. At home tvOS handles Back. Play/Pause controls radar playback or optional scene rotation elsewhere. Overlays and air quality detail suspend rotation.

On the web preserve native Tab order. Arrow keys use control geometry while respecting text editing, radar scrubbing and compact vertical scrolling. Swiping the reading changes cities. Dragging the hour strip scrolls the forecast. Restore focus and scroll position when the place and layout still match.

## Light and motion

[SwiftUI](../RAYN/VisualEffects/DynamicSkyView.swift) and the [browser](../Web/src/atmosphere.js) use solar elevation, bearing, cloud cover and visibility. The decorative sun follows a short arc on the left, moving to the right in compact web mode. Stationary stars fade with twilight, cloud and mist. Astronomy supplies calculated angles and event times.

Darken the center and edges behind white text. Detail pages suppress the sun and stars and soften precipitation. TV panels use tinted gradients. Web panels use translucent fills and local blur. Reduce Transparency makes panels opaque and hides TV precipitation.

Refresh sunlight every minute on TV and every five minutes on the web. Reuse a 320 × 180 cloud texture. Only precipitation needs continuous sky animation. Wind drives illustrative particle drift. TV caps the particle surface at 1536 pixels wide and requests up to 30 frames per second. Text and charts retain display resolution. Reduced motion freezes particles. Inactive views stop animation. Dim Flashing Lights disables TV storm flashes.

Build the tvOS target in Xcode and [verify on hardware](PHYSICAL_DEVICE_RELEASE_CHECKLIST.md). Check remote focus, contrast and sustained performance with long names, signed and three-digit temperatures, bright clouds and rain at night.
