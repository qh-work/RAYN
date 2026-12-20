# Contributing to RAYN Weather

Thank you for helping improve RAYN Weather. Contributions should preserve the project's real-data, provider-neutral, and television-first design.

See the [development handoff (中文)](docs/HANDOFF.md) for the active branches, platform entry points, known issues and Android release checks.

## Before opening a pull request

1. Search existing issues and pull requests.
2. Open an issue before a broad visual redesign, new external provider, breaking model change, or large dependency.
3. Keep one pull request focused on one problem.
4. Do not commit credentials, user locations, signing teams, device identifiers, DerivedData, or Xcode user state.

## Architecture rules

- SwiftUI views consume `WeatherSnapshot` and provider-neutral models. Use the [corresponding browser adapters](docs/ARCHITECTURE.md) for the web client.
- Decode external JSON and perform unit conversion inside the corresponding provider adapter.
- Register tvOS provider choices in `ProviderConfiguration.swift`. Keep source selection out of presentation code.
- Missing or uncovered data stays missing. Do not invent values, radar frames, or a fallback city.
- Test fixtures may be used only by tests and previews that cannot enter the production startup path.
- Record provider attribution, coverage, licensing, and refresh semantics in `docs/DATA_SOURCES.md`.

## tvOS interaction and performance

- Every interactive element must work with the Siri Remote focus engine.
- Provide useful accessibility labels or hints for new controls.
- Check focused scaling for clipping at 1080p and 4K logical layouts.
- Keep MapKit, tile overlays, and particle effects out of unrelated scene transitions.
- Do not reduce functionality or animation frame rate as a substitute for finding a performance regression.

## Verification

Use Xcode 27 and a tvOS 27 simulator on a Mac. The [verification helper](docs/INSTALLATION.md) runs project, language, core and XCTest checks. Add `--ui` to run the offline Siri Remote suite. For focus, navigation, radar or rendering changes, check on [physical hardware](docs/PHYSICAL_DEVICE_RELEASE_CHECKLIST.md) when available.

~~~sh
bash Scripts/verify-mac.command --ui
~~~

Linux can run the [portable checks](docs/CHANGE_RECORDS/2026-12-14-forecast-and-web.md#reproduce-the-linux-checks). List separately any checks that require Apple platforms.

For the browser, use Node.js 20 or later and the [Playwright setup](Web/README.md#检查改动). Run from the repository root.

~~~sh
npm --prefix Web test
python3 Web/test/browser.py
~~~

Check a page using the keyboard and touch controls. Confirm that other places' data never appears during a city change. Use public locations for shared screenshots. Document the provider and capture date for samples.

Keep all supported languages complete in the String Catalogs. Use stable enum or model values for logic. Translating a display string should leave behavior unchanged.

## Commit and pull-request style

Use concise, imperative commit messages. Conventional prefixes such as `feat:`, `fix:`, `perf:`, `test:`, and `docs:` are welcome but not mandatory.

A pull request should explain the user-visible outcome, affected providers or scenes, verification performed, and any remaining hardware or regional limitations.
