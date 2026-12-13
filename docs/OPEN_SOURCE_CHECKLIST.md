# Open-source release checklist

Use a clean checkout of the exact commit being published. Leave unverified items open and record the reason. Earlier hardware results and browser screenshots cannot establish acceptance of a new tvOS build.

## Source and privacy

- [ ] Review tracked files and the final download archive for signing teams, device IDs, account details, personal paths or email addresses, saved locations, API keys, JWTs, certificates, provisioning profiles, `.env` files and private `.xcconfig` overrides.
- [ ] Exclude `.build/`, DerivedData, `xcuserdata`, device logs, crash reports, result bundles, assistant workspace metadata, `Web/node_modules/` and `Web/dist/` from source. Review any separately distributed HTML, video, screenshot or sample data for private information.
- [ ] Include the shared Xcode scheme, app resources, [privacy manifest](../RAYN/Resources/PrivacyInfo.xcprivacy), tests, `Scripts/Fixtures/`, `Web/package-lock.json` and asset licenses. Confirm [PRIVACY.md](../PRIVACY.md) and the in-app disclosures match permission prompts, provider requests and local storage on each platform.

## Bundled map

- [ ] Check that `RAYN/Resources/Assets.xcassets/WeatherAtlas.dataset/Contents.json` references the nonempty `WeatherAtlas.bin` and that `Web/src/atlas-data.js` ships with the web sources.
- [ ] Review `WeatherAtlasTests` in the simulator's `Unit.xcresult` to verify the app can load the compiled asset, project map layers and display localized labels.
- [ ] From the repository root run `python3 Scripts/Atlas/generate.py --check` and record the SHA-256. Run `node --test Web/test/atlas.test.js` to check the archive structure, coordinates, labels and map rendering. Investigate digest changes against the [Natural Earth sources](../Scripts/Atlas/README.md) before regenerating either copy.
- [ ] Check the home map in both apps. It should show the selected city's temperature and geographic labels without requesting live radar tiles. Verify radar separately.

## Build and behavior

- [ ] On a Mac, run `bash Scripts/verify-mac.command --release --ui --live` from the project root. Keep separate results for Debug, unsigned Release, unit tests, UI tests and public provider requests. Investigate every skip. Repeat failed or blocked steps before claiming coverage.
- [ ] Run `ruby Scripts/Checks/verify-mac.rb` for the 16 host checks of simulator selection, cleanup and test-result handling. Complete the [physical Apple TV checklist](PHYSICAL_DEVICE_RELEASE_CHECKLIST.md) for signing, remote focus, A12 performance and live radar.
- [ ] Run `bash Scripts/verify-mac.command --ui` without internet access. Confirm the Debug weather pages say **UI TEST** and there are no skips. Keep these test attachments separate from live captures. Verify that `--run`, `--screenshot` and the signed Release build use live services.
- [ ] With Node.js 20 or later, run `cd Web`, `npm ci --ignore-scripts`, `npm test` and `npm run build`. Check `npm start` and the generated `dist/RAYN.html` independently. Verify keyboard and touch controls, narrow and TV-sized layouts, denied location, offline errors and retry.
- [ ] From `Web/`, run `python3 test/browser.py` with Python Playwright and its Chromium and WebKit browsers installed. These tests intercept provider requests. Check live services separately, including map attribution over HTTP or HTTPS.
- [ ] Verify native startup waits for city selection or an existing preference. Confirm the live web page selects a URL preset, saved favorite or Shanghai. Neither live app should substitute screenshots, test data or generated radar for unavailable observations.
- [ ] If shipping `RAYN-Preview.html` separately, check the sample dates, public coordinates, redistribution rights and visible sample label. Confirm it works without automatic provider requests and leaves live favorites and preferences untouched.
- [ ] Keep provider parsing and service selection outside views. Check `RAYNProviderConfiguration` and the web adapters for forecast, air quality, geocoding, marine, alerts and radar. Verify that replacing a service leaves unrelated pages and providers working.

## Rights and publication

- [ ] Retain the [MIT license](../LICENSE) and copyright notice. Verify the rights and credits for icons, fonts, artwork, moon imagery, fixtures and published media. Preserve the [Inter font license](../Web/assets/Inter-OFL.txt) in web distributions.
- [ ] Check [provider terms](DATA_SOURCES.md) and [notices](../NOTICE.md) for the intended audience, commercial use, regional coverage, attribution, caching and request limits. Verify Open-Meteo and CAMS, NOAA/NWS, RainViewer, Apple Maps or OpenStreetMap as applicable. Review Apple Weather attribution separately for WeatherKit builds.
- [ ] Update the README files, [installation guide](INSTALLATION.md), [changelog](../CHANGELOG.md), [roadmap](ROADMAP.md), [media gallery](media/README.md) and [dated change record](CHANGE_RECORDS/). Label native captures, live browser views and offline samples clearly. State supported versions, test environments and outstanding limitations.
- [ ] Verify the release commit signature and CI result for that commit. Push the signed release tag pointing to it, verify the tag, and review the GitHub release notes and artifacts before publication.
