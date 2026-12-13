import XCTest

/// Exercise the focus engine with a Siri Remote. Element identifiers describe
/// roles, so translated labels and today's conditions can change independently.
final class RAYNUITests: XCTestCase {
    @MainActor
    func testWelcomeOffersCitySearchBeforeLocationAccess() throws {
        try withApp(scene: "current", city: nil) { tv in
            for id in ["welcome-search", "welcome-location", "settings-button"] { tv.expectOnScreen(id) }
            XCTAssertFalse(tv.element("weather-retry").exists)
            XCTAssertFalse(tv.element("scene-current").exists)
            capture("welcome")
            tv.focus("welcome-search")
            tv.move(.select, to: "city-query")
            XCTAssertFalse(tv.expect("search-submit").isEnabled)
            XCTAssertFalse(tv.element("saved-city").exists)
            tv.press(.menu)
            tv.expectGone("city-query")
            tv.expect("welcome-search")
        }
    }

    @MainActor
    func testPrivacyPolicyIsReadableBeforeChoosingACity() throws {
        try withApp(scene: "current", city: nil) { tv in
            tv.expect("welcome-search")
            tv.openSettings()
            tv.focus("settings-about")
            tv.press(.select)
            // The source list varies by provider. Never select an external
            // attribution link while navigating to the in-app policy.
            let focus = tv.app.descendants(matching: .any).matching(
                NSPredicate(format: "hasFocus == true AND (identifier BEGINSWITH %@ OR identifier == %@)",
                            "source-", "privacy")
            ).firstMatch
            var seen = Set<String>()
            while true {
                guard focus.waitForExistence(timeout: 3), seen.insert(focus.identifier).inserted else {
                    XCTFail("Could not reach privacy information after \(seen)")
                    return
                }
                if focus.identifier == "privacy" { break }
                let link = tv.element(focus.identifier)
                tv.press(.down)
                XCTAssertTrue(link.wait(for: \.hasFocus, toEqual: false, timeout: 3))
            }
            tv.move(.down, to: "privacy-policy")
            tv.press(.select)
            tv.expect("privacy-content")
            tv.expectFocus("detail-close")
            for section in ["location", "search", "weather", "radar", "logs", "storage", "contact"] {
                let id = "privacy-" + section
                tv.move(.down, to: id)
                tv.expectOnScreen(id)
            }
            capture("privacy-contact")
            tv.press(.menu)
            tv.expectGone("privacy-content")
            tv.expectFocus("privacy-policy")
            tv.press(.menu)
            tv.expectGone("settings-about")
            tv.expect("welcome-search")
        }
    }

    @MainActor
    func testMenuReturnsToHomeFromRoot() throws {
        try withApp(scene: "current", allowUnavailable: true) { tv in
            tv.press(.menu)
            let left = NSPredicate(format: "state != %d", XCUIApplication.State.runningForeground.rawValue)
            let expectation = XCTNSPredicateExpectation(predicate: left, object: tv.app)
            XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 5), .completed,
                           "Back on the root scene should let tvOS return to the Home Screen")
        }
    }

    @MainActor
    func testHomeShowsCityForecastAndAstronomyShortcuts() throws {
        try withApp(scene: "current", city: "new-york", language: "en", locale: "en_US") { tv in
            tv.expectFocus("location-switcher")
            let header = ["location-switcher", "local-clock", "nav-radar", "nav-astronomy", "settings-button"]
            let metrics = ["air-summary", "wind-summary", "humidity-summary"]
            for id in header + ["current-details"] + metrics { tv.expectOnScreen(id) }
            for id in ["nav-current", "nav-hourly", "nav-daily", "nav-airQuality"] {
                XCTAssertFalse(tv.element(id).exists, "Unexpected navigation tab on the home screen: \(id)")
            }
            for row in [header, metrics] {
                let frames = row.map { tv.element($0).frame }
                for (left, right) in zip(frames, frames.dropFirst()) {
                    XCTAssertLessThan(left.midX, right.midX)
                    XCTAssertEqual(left.midY, right.midY, accuracy: tv.app.frame.height * 0.025)
                }
            }
            XCTAssertLessThan(tv.element("location-switcher").frame.midX, tv.app.frame.midX)
            XCTAssertGreaterThan(tv.element("local-clock").frame.midX, tv.app.frame.midX)
            tv.expectHomeRows(hours: 9, days: 10)
            capture("home-new-york")
            tv.move(.right, to: "nav-radar")
            tv.move(.down, to: "daily-summary")
            tv.move(.up, within: ["nav-radar", "nav-astronomy", "settings-button"])
            tv.focus("nav-radar")
            tv.move(.right, to: "nav-astronomy")
            tv.expectScene("current")
            tv.press(.select)
            tv.expectScene("astronomy")
            tv.expect("sun-details")
            tv.expect("moon-details")
            tv.press(.menu)
            tv.expectScene("current")
        }
    }

    @MainActor
    func testHomeHeadingAndMetricCardsOpenTheMatchingDetails() throws {
        try withApp(scene: "current") { tv in
            // A weather warning takes the place of the hourly headline.
            // Only open the control that actually received focus.
            let heading = tv.focusHomeHeading()
            tv.press(.select)
            switch heading {
            case "hourly-summary":
                tv.expectScene("hourly")
                tv.expect("hour-readout")
            case "official-alerts":
                tv.expect("official-alert-list")
                tv.expectFocus("detail-close")
            case "weather-advisory":
                tv.expect("official-alerts")
                tv.expectFocus("detail-close")
            default:
                XCTFail("Unexpected hourly header \(heading)")
                return
            }
            tv.press(.menu)
            tv.expectGone("detail-close")
            tv.expectScene("current")

            for id in ["wind-summary", "humidity-summary"] {
                tv.focus(id)
                XCTAssertFalse(try XCTUnwrap(tv.element(id).value as? String).isEmpty)
                tv.press(.select)
                tv.expectFocus("detail-close")
                tv.expect("official-alerts")
                tv.press(.menu)
                tv.expectGone("detail-close")
                tv.expectScene("current")
            }
        }
    }

    @MainActor
    func testFarViewingDistanceKeepsTheForecastAndReadingOrder() throws {
        try withApp(scene: "current", language: "de", locale: "de_DE") { tv in
            tv.openSettings()
            tv.move(.down, to: "settings-display")
            tv.move(.select, to: "option-celsius")
            tv.focus("option-far")
            tv.press(.select)
            tv.expectSelected("option-far")
            tv.press(.menu)
            tv.expectGone("settings-display")
            tv.expectScene("current")
            tv.expectHomeRows(hours: 7, days: 7)
            tv.expectOnScreen("air-summary")
            tv.expectOnScreen("wind-summary")
            XCTAssertFalse(tv.element("humidity-summary").exists)
            capture("home-far-german")
        }
    }

    @MainActor
    func testCurrentConditionsAndAlertsReturnOneLayerAtATime() throws {
        try withApp(scene: "current") { tv in
            tv.focusConditions()
            tv.press(.select)
            tv.expectFocus("detail-close")
            tv.expect("official-alerts")
            capture("current-conditions")
            // The advisory column can receive focus first when it has content.
            tv.press(.down)
            XCTAssertTrue(tv.element("detail-close").wait(for: \.hasFocus, toEqual: false, timeout: 3))
            if !tv.element("official-alerts").hasFocus { tv.move(.left, to: "official-alerts") }
            tv.press(.select)
            tv.expect("official-alert-list")
            tv.expectFocus("detail-close")
            tv.press(.menu)
            tv.expectGone("official-alert-list")
            tv.expect("official-alerts")
            tv.expect("detail-close")
            tv.press(.menu)
            tv.expectGone("detail-close")
            tv.expectScene("current")
        }
    }

    @MainActor
    func testHomeHourOpensMatchingForecastAndSupportsScrubbing() throws {
        try withApp(scene: "current") { tv in
            tv.focusHomeHeading()
            tv.move(.down, within: ["hour-now", "hour-preview", "solar-event"])
            tv.focus("hour-preview", at: 2)
            let preview = tv.button("hour-preview", at: 2).label
            XCTAssertFalse(preview.isEmpty)
            tv.press(.select)
            tv.expectScene("hourly")
            let readout = tv.expect("hour-readout")
            XCTAssertEqual(tv.buttons("hour-point").count, 24)
            // A sunrise or sunset can occupy a slot in the strip. Match the
            // actual time and condition, not the column number.
            let match = tv.buttons("hour-point").matching(
                NSPredicate(format: "label == %@ AND hasFocus == true", preview)
            ).firstMatch
            XCTAssertTrue(match.waitForExistence(timeout: 4), "Expected the selected preview hour")
            let index = try tv.focusedIndex("hour-point")
            XCTAssertTrue(tv.button("hour-point", at: index).isSelected)
            let initial = readout.label
            tv.move(.right, to: "hour-point", at: index + 1)
            tv.expectLabelChange(readout, from: initial)
            tv.move(.left, to: "hour-point", at: index)
            XCTAssertTrue(readout.wait(for: \.label, toEqual: initial, timeout: 3))
            capture("hourly-remote-selection")
            tv.press(.menu)
            tv.expectScene("current")
            if tv.buttons("solar-event").count > 0 {
                tv.focus("solar-event", at: 0)
                // The strip is under 24 hours long. In Beijing, an earlier
                // clock reading can only mean tomorrow, regardless of locale.
                let event = tv.button("solar-event", at: 0)
                let date = try XCTUnwrap(event.value as? String)
                XCTAssertFalse(date.isEmpty)
                let time = try clockReading(event.label)
                let now = try clockReading(tv.expect("local-clock").label)
                let preview = tv.button("day-preview", at: time < now ? 1 : 0)
                XCTAssertTrue(preview.label.hasPrefix(date), "The event and its forecast must name the same date")
                tv.press(.select)
                if time < now {
                    let detail = tv.expect("day-detail")
                    tv.expectFocus("detail-close")
                    let heading = detail.descendants(matching: .any)
                        .matching(NSPredicate(format: "label == %@", date)).firstMatch
                    XCTAssertTrue(heading.waitForExistence(timeout: 3), "Expected the selected solar event's date")
                    let previous = tv.expect("day-previous")
                    XCTAssertTrue(previous.isEnabled)
                    // Going back exactly one day must land on today.
                    tv.focus("day-previous")
                    tv.press(.select)
                    XCTAssertTrue(previous.wait(for: \.isEnabled, toEqual: false, timeout: 3))
                } else {
                    tv.expectScene("astronomy")
                    tv.expect("sun-details")
                }
                tv.press(.menu)
                tv.expectGone("day-detail")
                tv.expectScene("current")
            }
        }
    }

    private func clockReading(_ label: String) throws -> String {
        let range = try XCTUnwrap(label.range(of: #"[0-2][0-9]:[0-5][0-9]"#, options: .regularExpression),
                                  "Missing 24-hour clock time in \(label)")
        return String(label[range])
    }

    @MainActor
    func testHomeDayOpensDirectlyAndRestoresThePreviewRow() throws {
        try withApp(scene: "current") { tv in
            let dates = tv.buttons("day-preview").allElementsBoundByIndex.map(\.label)
            XCTAssertEqual(Set(dates).count, 10, "VoiceOver must distinguish dates with the same weekday")
            // The right column spans the full height. Moving across from the
            // hourly title should reach a nearby date, not the top of the list.
            let heading = tv.focusHomeHeading()
            tv.move(.right, within: ["day-preview"])
            let nearby = try tv.focusedIndex("day-preview")
            let row = tv.button("day-preview", at: nearby).frame
            XCTAssertEqual(row.midY, tv.element(heading).frame.midY, accuracy: row.height)
            tv.focus("daily-summary")
            tv.move(.down, to: "day-preview", at: 0)
            tv.press(.select)
            tv.expect("day-detail")
            tv.expectFocus("detail-close")
            XCTAssertFalse(tv.expect("day-previous").isEnabled)
            XCTAssertTrue(tv.expect("day-next").isEnabled)
            tv.focus("day-next")
            tv.press(.select)
            XCTAssertTrue(tv.expect("day-previous").wait(for: \.isEnabled, toEqual: true, timeout: 3))
            tv.press(.menu)
            tv.expectGone("day-detail")
            tv.expectScene("current")
            tv.expectFocus("day-preview", at: 1)
            tv.focus("day-preview", at: 9)
            tv.press(.select)
            tv.expect("day-detail")
            XCTAssertTrue(tv.expect("day-previous").isEnabled)
            XCTAssertFalse(tv.expect("day-next").isEnabled)
            tv.press(.menu)
            tv.expectGone("day-detail")
            tv.expectFocus("day-preview", at: 9)
            tv.openScene("daily")
            tv.expect("daily-preview")
            tv.expectFocus("day-row", at: 0)
        }
    }

    @MainActor
    func testDailyForecastSupportsRemoteSelectionAndDetail() throws {
        try withApp(scene: "daily") { tv in
            tv.expect("daily-preview")
            XCTAssertEqual(tv.buttons("day-row").count, 10)
            tv.expectFocus("day-row", at: 0)
            capture("10-day-list")
            for index in 1...3 { tv.move(.down, to: "day-row", at: index) }
            tv.press(.select)
            tv.expect("day-detail")
            tv.expectFocus("detail-close")
            XCTAssertTrue(tv.expect("day-previous").isEnabled)
            XCTAssertTrue(tv.expect("day-next").isEnabled)
            capture("day-4-detail")
            tv.press(.menu)
            tv.expectGone("day-detail")
            tv.expectFocus("day-row", at: 3)

            for index in 4...9 { tv.move(.down, to: "day-row", at: index) }
            capture("10-day-last-row-focus")
            tv.press(.select)
            tv.expect("day-detail")
            XCTAssertFalse(tv.expect("day-next").isEnabled)
            tv.move(.down, to: "day-previous")
            tv.press(.select)
            XCTAssertTrue(tv.expect("day-next").wait(for: \.isEnabled, toEqual: true, timeout: 3))
            tv.press(.menu)
            tv.expectGone("day-detail")
            tv.expectFocus("day-row", at: 8)
            for index in stride(from: 7, through: 0, by: -1) {
                tv.move(.up, to: "day-row", at: index)
            }
            tv.press(.menu)
            tv.expectScene("current")
        }
    }

    @MainActor
    func testHourlyDailyAndRadarSceneHandoffRemainsResponsive() throws {
        try withApp(scene: "hourly") { tv in
            tv.expect("hour-readout")
            tv.openScene("daily")
            tv.expect("day-row")
            tv.openScene("radar")
            XCTAssertFalse(tv.element("scene-airQuality").exists)
            let state = tv.expectOne(["radar-play", "radar-retry"], timeout: 30)
            if state == "radar-play" {
                tv.expect("radar-timeline")
                tv.expect("radar-frame-time")
                tv.press(.playPause)
                tv.expectScene("radar")
            } else {
                XCTAssertTrue(tv.expect("radar-retry").isEnabled)
            }
            capture("radar-scene")
            tv.press(.menu)
            tv.expectScene("current")
        }
    }

    @MainActor
    func testRepeatedTraversalAcrossAllScenesKeepsAppAlive() throws {
        try withApp(scene: "current") { tv in
            let scenes = ["current", "hourly", "daily", "radar", "astronomy"]
            for pass in 0..<3 {
                let order = pass.isMultiple(of: 2) ? scenes : Array(scenes.reversed())
                for scene in order.dropFirst() {
                    tv.openScene(scene)
                    XCTAssertEqual(tv.app.state, .runningForeground)
                }
            }
            capture("scene-traversal-stress")
        }
    }

    @MainActor
    func testSettingsButtonOpensFullScreenControls() throws {
        try withApp(scene: "daily") { tv in
            XCTAssertFalse(tv.element("automatic-rotation").exists)
            tv.focus("nav-astronomy")
            capture("navigation-focus-safe-area")
            tv.move(.right, to: "settings-button")
            tv.press(.select)
            tv.expectFocus("settings-cities")
            tv.expect("city-query")
            tv.move(.down, to: "settings-display")
            tv.expect("option-celsius")
            tv.move(.down, to: "settings-rotation")
            tv.expect("automatic-rotation")
            XCTAssertFalse(tv.expect("rotation-increase").isEnabled)
            XCTAssertFalse(tv.element("visible-airQuality").exists)
            tv.move(.down, to: "settings-about")
            tv.expect("source-open-meteo")
            tv.move(.up, to: "settings-rotation")
            tv.move(.select, to: "automatic-rotation")
            tv.press(.select)
            XCTAssertTrue(tv.expect("rotation-increase").wait(for: \.isEnabled, toEqual: true, timeout: 3))
            let duration = tv.expect("scene-duration")
            let before = duration.label
            tv.focus("rotation-increase")
            tv.press(.select)
            tv.expectLabelChange(duration, from: before)
            capture("full-screen-settings")
            tv.press(.menu)
            tv.expectGone("settings-rotation")
            tv.expectScene("daily")
            tv.press(.playPause)
            tv.expect("rotation-paused")
            tv.press(.playPause)
            tv.expectGone("rotation-paused")
            tv.expectScene("daily")
        }
    }

    @MainActor
    func testDisplayOptionsRemainSelectedWhenSettingsReopen() throws {
        // Long labels and a non-default language also exercise the settings
        // layout when a public forecast cannot be downloaded.
        try withApp(scene: "current", language: "de", locale: "de_DE", allowUnavailable: true) { tv in
            let hasForecast = tv.element("scene-current").exists
            tv.openSettings()
            tv.move(.down, to: "settings-display")
            tv.move(.select, to: "option-celsius")
            tv.move(.right, to: "option-fahrenheit")
            tv.press(.select)
            tv.expectSelected("option-fahrenheit")
            XCTAssertFalse(tv.element("option-celsius").isSelected)
            tv.focus("option-twelveHour")
            tv.press(.select)
            tv.expectSelected("option-twelveHour")
            for id in ["settings-display", "option-celsius", "option-fahrenheit", "option-far"] {
                tv.expectOnScreen(id)
            }
            capture("display-settings-german")
            tv.press(.menu)
            tv.expectGone("settings-display")
            if hasForecast {
                tv.expectScene("current")
                // Longer clock labels reduce the strip, keeping all ten days.
                tv.expectHomeRows(hours: 7, days: 10)
                tv.expectOnScreen("humidity-summary")
            }
            tv.openSettings()
            tv.move(.down, to: "settings-display")
            tv.move(.select, to: "option-fahrenheit")
            tv.expectSelected("option-fahrenheit")
            tv.expectSelected("option-twelveHour")
        }
    }

    @MainActor
    func testCustomSceneOrderReachesTheNavigationBar() throws {
        try withApp(scene: "daily") { tv in
            tv.openRotationSettings()
            XCTAssertFalse(tv.expect("scene-earlier-current").isEnabled)
            tv.focus("scene-later-current")
            tv.press(.select)
            XCTAssertTrue(tv.expect("scene-earlier-current").wait(for: \.isEnabled, toEqual: true, timeout: 3))
            tv.press(.menu)
            tv.expectGone("settings-rotation")
            tv.expectScene("daily")
            XCTAssertLessThan(tv.element("nav-hourly").frame.midX, tv.element("nav-current").frame.midX)
            tv.openScene("hourly")
        }
    }

    @MainActor
    func testHidingHomeKeepsAirQualityAndAlertAccessInTheHeader() throws {
        try withApp(scene: "current") { tv in
            tv.openRotationSettings()
            tv.focus("visible-current")
            tv.expectSelected("visible-current")
            tv.press(.select)
            XCTAssertTrue(tv.expect("visible-current").wait(for: \.isSelected, toEqual: false, timeout: 3))
            tv.press(.menu)
            tv.expectGone("settings-rotation")
            tv.expectScene("hourly")
            XCTAssertFalse(tv.element("nav-current").exists)
            tv.expectOnScreen("air-summary")
            tv.expectOnScreen("official-alerts")
            tv.focus("official-alerts")
            tv.press(.select)
            tv.expect("official-alert-list")
            tv.expectFocus("detail-close")
            tv.press(.menu)
            tv.expectGone("official-alert-list")
            tv.expectScene("hourly")
            tv.openScene("airQuality")
            tv.press(.menu)
            tv.expectScene("hourly")
        }
    }

    @MainActor
    func testHiddenForecastPagesLeaveNoDeadButtonsOnHome() throws {
        try withApp(scene: "current") { tv in
            tv.openRotationSettings()
            tv.focus("visible-current")
            for scene in ["hourly", "daily", "radar", "astronomy"] {
                let option = "visible-" + scene
                tv.move(.down, to: option)
                tv.expectSelected(option)
                tv.press(.select)
                XCTAssertTrue(tv.expect(option).wait(for: \.isSelected, toEqual: false, timeout: 3))
            }
            tv.press(.menu)
            tv.expectGone("settings-rotation")
            tv.expectScene("current")
            for id in ["nav-radar", "nav-astronomy", "hourly-summary", "hour-now", "hour-preview",
                       "solar-event", "daily-summary", "day-preview"] {
                XCTAssertEqual(tv.buttons(id).count, 0, "Hidden destination left a focus stop: \(id)")
            }
            tv.focus("air-summary")
            tv.move(.right, to: "wind-summary")
            tv.move(.right, to: "humidity-summary")
        }
    }

    @MainActor
    func testCityPickerRestoresSelectionAndSearchEntersTheField() throws {
        try withApp(scene: "current") { tv in
            let city = tv.expect("location-switcher")
            let first = try XCTUnwrap(city.value as? String)
            tv.expectFocus("location-switcher")
            tv.press(.select)
            tv.expectFocus("saved-city", at: 0)
            XCTAssertEqual(tv.buttons("saved-city").count, 3)
            XCTAssertTrue(tv.button("saved-city", at: 0).isSelected)
            tv.expect("use-current-location")
            capture("public-city-picker")

            tv.move(.down, to: "saved-city", at: 1)
            tv.press(.select)
            tv.expectGone("city-search")
            try tv.waitForWeather(scene: "current")
            let second = try XCTUnwrap(tv.expect("location-switcher").value as? String)
            XCTAssertNotEqual(first, second)

            tv.focus("location-switcher")
            tv.press(.select)
            tv.expectFocus("saved-city", at: 1)
            XCTAssertTrue(tv.button("saved-city", at: 1).isSelected)
            tv.move(.left, to: "city-search")
            tv.press(.select)
            tv.expectGone("city-search")
            tv.expect("settings-cities")
            tv.expectFocus("city-query")
            XCTAssertFalse(tv.expect("search-submit").isEnabled)
            tv.press(.menu)
            tv.expectGone("settings-cities")
            tv.expectScene("current")
        }
    }

    @MainActor
    func testAirQualityOpensFromHomeAndBackRestoresWeather() throws {
        try withApp(scene: "current") { tv in
            XCTAssertFalse(tv.element("nav-airQuality").exists)
            tv.openScene("airQuality")
            let state = tv.expectOne(["air-index", "air-retry"], timeout: 30)
            if state == "air-index" {
                tv.expectOnScreen("air-index")
                XCTAssertFalse(tv.element("air-retry").exists)
                tv.expectSelected("air-index")
                for pollutant in ["pm25", "pm10", "o3", "no2", "so2", "co"] {
                    tv.expectOnScreen("air-pollutant-" + pollutant)
                }
                tv.focus("nav-current")
                tv.move(.down, to: "air-index")
                tv.press(.right)
                if tv.element("air-pollutant-no2").hasFocus { tv.press(.up) }
                tv.expectFocus("air-pollutant-pm25")
                tv.press(.select)
                tv.expectSelected("air-pollutant-pm25")
                XCTAssertFalse(tv.element("air-index").isSelected)
                tv.move(.down, to: "air-pollutant-no2")
                if tv.expectOne(["air-hour", "air-hour-unavailable"], timeout: 5) == "air-hour" {
                    tv.press(.down)
                    let index = try tv.focusedIndex("air-hour")
                    let count = tv.buttons("air-hour").count
                    if count > 1 {
                        let step = index + 1 < count ? 1 : -1
                        tv.move(step > 0 ? .right : .left, to: "air-hour", at: index + step)
                    }
                }
            } else {
                XCTAssertTrue(tv.expect("air-retry").isEnabled)
            }
            capture("air-quality")
            tv.press(.menu)
            tv.expectScene("current")
            tv.expect("current-details")
        }
    }

    @MainActor
    func testAstronomyShowsSunMoonAndOnlyUsesMarineSpaceWhenAvailable() throws {
        try withApp(scene: "astronomy", city: "vancouver") { tv in
            tv.expectOnScreen("sun-details")
            tv.expectOnScreen("moon-details")
            tv.focus("nav-astronomy")
            tv.move(.down, to: "moon-details")
            tv.move(.left, to: "sun-details")
            tv.press(.select)
            tv.expect("solar-path")
            tv.expectFocus("detail-close")
            capture("sun-path")
            tv.press(.menu)
            tv.expectGone("solar-path")
            tv.expectFocus("sun-details")

            tv.move(.right, to: "moon-details")
            tv.press(.select)
            tv.expectFocus("detail-close")
            XCTAssertEqual(tv.buttons("lunar-day").count, 14)
            tv.press(.down)
            let firstWeek = try tv.focusedIndex("lunar-day")
            XCTAssertLessThan(firstWeek, 7)
            tv.move(.down, to: "lunar-day", at: firstWeek + 7)
            let date = tv.button("lunar-day", at: firstWeek + 7)
            XCTAssertTrue(date.wait(for: \.isSelected, toEqual: true, timeout: 3))
            XCTAssertFalse(try XCTUnwrap(date.value as? String).isEmpty)
            capture("moon-calendar-second-week")
            tv.press(.menu)
            tv.expectGone("lunar-day")
            tv.expectFocus("moon-details")

            if tv.element("marine-details").exists {
                XCTAssertFalse(tv.element("marine-retry").exists)
                tv.expectOnScreen("marine-details")
                capture("astronomy-with-marine")
                tv.move(.down, to: "marine-details")
                tv.press(.select)
                tv.expectFocus("detail-close")
                tv.press(.menu)
                tv.expectGone("detail-close")
            } else {
                capture("astronomy-without-marine")
            }
            tv.expectScene("astronomy")
        }
    }

    @MainActor
    private func withApp(scene: String, city: String? = "beijing", language: String = "zh-Hans",
                         locale: String = "zh_CN", allowUnavailable: Bool = false,
                         _ body: (TV) throws -> Void) throws {
        #if DEBUG
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(\(language))", "-AppleLocale", locale, "--rayn-scene=\(scene)"]
        // An unrecognized public key also enables the isolated, in-memory
        // store, with no selected city and no request for the owner's location.
        app.launchEnvironment["RAYN_CAPTURE_LOCATION"] = city ?? "unselected"
        app.launchEnvironment["RAYN_CAPTURE_FAVORITES"] = city.map { "\($0),shanghai,london" } ?? "unselected"
        app.launchEnvironment["RAYN_INITIAL_SCENE"] = scene
        app.launchEnvironment["RAYN_KEEP_CONTROLS_VISIBLE"] = "1"
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        let tv = TV(app: app)
        if city != nil { try tv.waitForWeather(scene: scene, allowUnavailable: allowUnavailable) }
        try body(tv)
        #else
        // Release ignores the public-city arguments and would use the owner's settings.
        XCTFail("Run the UI suite in Debug so public cities and isolated settings are available.")
        #endif
    }

    @MainActor
    private func capture(_ name: String) {
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }
}

@MainActor
private struct TV {
    let app: XCUIApplication

    func press(_ button: XCUIRemote.Button) { XCUIRemote.shared.press(button) }

    func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    func buttons(_ id: String) -> XCUIElementQuery {
        app.buttons.matching(identifier: id)
    }

    func button(_ id: String, at index: Int) -> XCUIElement {
        buttons(id).element(boundBy: index)
    }

    @discardableResult
    func expect(_ id: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let target = element(id)
        XCTAssertTrue(target.waitForExistence(timeout: 5), "Missing \(id)", file: file, line: line)
        return target
    }

    func expectOne(_ ids: [String], timeout: TimeInterval, file: StaticString = #filePath, line: UInt = #line) -> String {
        let choices = app.descendants(matching: .any).matching(NSPredicate(format: "identifier IN %@", ids)).firstMatch
        XCTAssertTrue(choices.waitForExistence(timeout: timeout), "Expected one of \(ids)", file: file, line: line)
        return choices.identifier
    }

    func expectGone(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element(id).waitForNonExistence(timeout: 5), "\(id) is still visible", file: file, line: line)
    }

    func expectOnScreen(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
        let frame = expect(id, file: file, line: line).frame
        XCTAssertFalse(frame.isEmpty, "\(id) has no size", file: file, line: line)
        XCTAssertTrue(app.frame.contains(frame), "\(id) extends outside the screen", file: file, line: line)
    }

    func expectSelected(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(expect(id, file: file, line: line).wait(for: \.isSelected, toEqual: true, timeout: 3),
                      "Expected selection on \(id)", file: file, line: line)
    }

    func expectLabelChange(_ target: XCUIElement, from label: String,
                           file: StaticString = #filePath, line: UInt = #line) {
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != %@", label), object: target)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 3), .completed,
                       "Expected a new value for \(target.identifier)", file: file, line: line)
    }

    func expectFocus(_ id: String, at index: Int? = nil, file: StaticString = #filePath, line: UInt = #line) {
        let target = index.map { button(id, at: $0) } ?? element(id)
        XCTAssertTrue(target.waitForExistence(timeout: 5) && target.wait(for: \.hasFocus, toEqual: true, timeout: 4),
                      "Expected focus on \(id) [\(index ?? 0)]", file: file, line: line)
    }

    func move(_ direction: XCUIRemote.Button, to id: String, at index: Int? = nil,
              file: StaticString = #filePath, line: UInt = #line) {
        press(direction)
        expectFocus(id, at: index, file: file, line: line)
    }

    @discardableResult
    func move(_ direction: XCUIRemote.Button, within ids: [String],
              file: StaticString = #filePath, line: UInt = #line) -> String {
        press(direction)
        let next = app.buttons.matching(NSPredicate(format: "identifier IN %@ AND hasFocus == true", ids)).firstMatch
        guard next.waitForExistence(timeout: 4) else {
            XCTFail("Expected focus in \(ids)", file: file, line: line)
            return ""
        }
        return next.identifier
    }

    func focusedIndex(_ id: String, file: StaticString = #filePath, line: UInt = #line) throws -> Int {
        try XCTUnwrap(buttons(id).allElementsBoundByIndex.firstIndex { $0.hasFocus },
                      "No focused \(id)", file: file, line: line)
    }

    func waitForWeather(scene: String, allowUnavailable: Bool = false) throws {
        let state = expectOne(["scene-" + scene, "weather-retry"], timeout: 40)
        if state == "weather-retry" {
            XCTAssertEqual(app.state, .runningForeground)
            XCTAssertFalse(element("location-switcher").exists)
            XCTAssertTrue(expect("weather-retry").isEnabled)
            if allowUnavailable { return }
            throw XCTSkip("The app reported that the public city's live forecast is unavailable and offered Retry.")
        }
        expectScene(scene)
    }

    func expectScene(_ scene: String, file: StaticString = #filePath, line: UInt = #line) {
        expect("scene-" + scene, file: file, line: line)
        if scene == "current" {
            expect("current-details", file: file, line: line)
        } else if scene != "airQuality" {
            expectSelected("nav-" + scene, file: file, line: line)
        }
    }

    func expectHomeRows(hours: Int, days: Int, file: StaticString = #filePath, line: UInt = #line) {
        expectOnScreen("current-details", file: file, line: line)
        expectOnScreen("hour-now", file: file, line: line)
        expectOnScreen("daily-summary", file: file, line: line)
        let slots = ["hour-now", "hour-preview", "solar-event"].flatMap { buttons($0).allElementsBoundByIndex }
            .map(\.frame)
        let rows = buttons("day-preview").allElementsBoundByIndex.map(\.frame)
        XCTAssertEqual(slots.count, hours, "Include the solar events in the strip", file: file, line: line)
        XCTAssertEqual(rows.count, days, file: file, line: line)
        let screen = app.frame
        let city = element("location-switcher").frame
        let current = element("current-details").frame
        let daily = element("daily-summary").frame
        let air = element("air-summary").frame
        // The header spans both columns. The daily forecast starts alongside
        // the current weather and extends down to the row of metric cards.
        XCTAssertLessThan(city.maxY, min(current.minY, daily.minY), file: file, line: line)
        XCTAssertLessThan(current.maxX, daily.minX, file: file, line: line)
        XCTAssertLessThan(daily.midY, current.midY, file: file, line: line)
        XCTAssertGreaterThan(daily.midX, screen.midX, file: file, line: line)
        for slot in slots {
            XCTAssertTrue(!slot.isEmpty && screen.contains(slot), "Clipped hour", file: file, line: line)
            XCTAssertLessThan(slot.maxX, daily.minX, file: file, line: line)
            XCTAssertGreaterThan(slot.minY, current.maxY, file: file, line: line)
            XCTAssertLessThan(slot.maxY, air.minY, file: file, line: line)
        }
        var previous = daily
        for row in rows {
            XCTAssertTrue(!row.isEmpty && screen.contains(row), "Clipped day", file: file, line: line)
            XCTAssertEqual(row.midX, daily.midX, accuracy: screen.width * 0.03, file: file, line: line)
            XCTAssertGreaterThan(row.midY, previous.midY, file: file, line: line)
            previous = row
        }
        XCTAssertEqual(previous.maxY, air.maxY, accuracy: screen.height * 0.04, file: file, line: line)
    }

    func focusConditions() {
        focus("location-switcher")
        move(.down, to: "current-details")
    }

    @discardableResult
    func focusHomeHeading() -> String {
        focusConditions()
        return move(.down, within: ["hourly-summary", "official-alerts", "weather-advisory"])
    }

    func openSettings() {
        focus("settings-button")
        move(.select, to: "settings-cities")
    }

    func openRotationSettings() {
        openSettings()
        move(.down, to: "settings-display")
        move(.down, to: "settings-rotation")
        move(.select, to: "automatic-rotation")
    }

    func openScene(_ scene: String, file: StaticString = #filePath, line: UInt = #line) {
        let home = element("scene-current").exists
        let shortcut: String
        switch scene {
        case "airQuality": shortcut = "air-summary"
        // This button stays available even when a warning replaces the headline.
        case "hourly" where home: shortcut = "hour-now"
        case "daily" where home: shortcut = "daily-summary"
        default: shortcut = "nav-" + scene
        }
        focus(shortcut, file: file, line: line)
        XCTAssertFalse(element("scene-" + scene).exists, "Moving focus should not open a page", file: file, line: line)
        press(.select)
        expectScene(scene, file: file, line: line)
    }

    /// Follow the actual focused control. Header order, number of icons and
    /// forecast columns can all change with preferences or live observations.
    func focus(_ id: String, at index: Int? = nil, file: StaticString = #filePath, line: UInt = #line) {
        let goal = index.map { button(id, at: $0) } ?? element(id)
        guard goal.waitForExistence(timeout: 5), goal.isEnabled else {
            XCTFail("Missing or disabled focus target \(id)", file: file, line: line)
            return
        }
        let controls = app.descendants(matching: .any)
        let focused = controls.matching(NSPredicate(format: "hasFocus == true")).firstMatch
        var route: [String] = []
        for _ in 0..<24 {
            if goal.hasFocus { return }
            guard focused.waitForExistence(timeout: 3) else {
                XCTFail("Focus was lost on the way to \(id): \(route)", file: file, line: line)
                return
            }
            // Resolve a stable element before pressing the remote. A query
            // filtered by hasFocus would follow the focus to the next item.
            let candidates = controls.matching(identifier: focused.identifier)
            guard let source = candidates.allElementsBoundByIndex.first(where: { $0.hasFocus }) else {
                XCTFail("Cannot locate the focused control before \(id)", file: file, line: line)
                return
            }
            if goal.hasFocus { return }
            let from = source.frame
            let to = goal.frame
            guard !from.isEmpty, !to.isEmpty else {
                XCTFail("Missing layout while seeking \(id) from \(source.identifier)", file: file, line: line)
                return
            }
            let position = "\(source.identifier)@\(Int(from.midX)),\(Int(from.midY))"
            guard !route.contains(position) else {
                XCTFail("Invalid focus path to \(id) via \(position): \(route)", file: file, line: line)
                return
            }
            route.append(position)
            let overlap = min(from.maxY, to.maxY) - max(from.minY, to.minY)
            if overlap > min(from.height, to.height) / 3 {
                press(to.midX > from.midX ? .right : .left)
            } else {
                press(to.midY > from.midY ? .down : .up)
            }
            guard source.wait(for: \.hasFocus, toEqual: false, timeout: 3) else {
                XCTFail("Remote stalled at \(position) while seeking \(id)", file: file, line: line)
                return
            }
        }
        XCTFail("Cannot reach \(id): \(route)", file: file, line: line)
    }
}
