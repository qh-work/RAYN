import Foundation
import Observation

extension CoreChecks {
    static func checkNavigationAndPresentation(fixture: WeatherSnapshot, radar: RadarSnapshot, now: Date) throws {
        try checkAlertReadingSections()
        var preferences = try JSONDecoder().decode(AppSettings.self, from: Data(
            #"{"sceneOrder":["daily","airQuality","current","daily","obsolete"],"hiddenScenes":["unknown"],"rotationSeconds":300}"#.utf8))
        try expect(preferences.rotationSeconds == 30 && preferences.visibleScenes.prefix(2) == [.daily, .current],
                   "legacy settings ignore unknown scenes, deduplicate and bound rotation time")
        preferences.moveScene(.current, by: -1)
        try expect(preferences.visibleScenes.first == .current, "one order step crosses obsolete detail entries")
        preferences.automaticRotation = true
        preferences.rotationSeconds = 8
        let clock = TestInstant()
        let navigator = BroadcastNavigator(settings: preferences, now: { clock.value })
        navigator.setActive(true)
        defer { navigator.setActive(false) }
        clock.elapse(4)
        navigator.interact()
        clock.elapse(4)
        navigator.processDeadlines()
        try expect(navigator.scene == .current && navigator.controlsVisible, "interaction extends both deadlines")
        clock.elapse(1)
        navigator.processDeadlines()
        try expect(!navigator.controlsVisible && navigator.scene == .current, "idle chrome and page rotation are independent")
        clock.elapse(3)
        navigator.processDeadlines()
        try expect(navigator.scene == .daily, "one elapsed interval advances exactly one visible page")
        navigator.setOverlay(.settings, presented: true)
        navigator.setOverlay(.cities, presented: true)
        navigator.setOverlay(.cities, presented: false)
        clock.elapse(89)
        navigator.processDeadlines()
        try expect(navigator.scene == .daily, "closing one overlay cannot resume rotation under another")
        navigator.setOverlay(.settings, presented: false)
        navigator.togglePause()
        clock.elapse(35)
        navigator.processDeadlines()
        try expect(navigator.scene == .daily, "manual pause survives elapsed time")
        navigator.togglePause()
        navigator.setActive(false)
        clock.elapse(100)
        navigator.setActive(true)
        navigator.processDeadlines()
        try expect(navigator.scene == .daily, "reactivation starts a fresh interval rather than catching up")
        preferences.hiddenScenes = [.current, .daily]
        navigator.configure(preferences)
        try expect(navigator.home == .hourly && navigator.scene == .hourly, "hidden home has a reachable replacement")
        navigator.step(by: -1)
        try expect(navigator.scene == .astronomy, "backward remote movement wraps and skips detail scenes")
        preferences.hiddenScenes = Set(BroadcastScene.allCases)
        preferences.normalizeSceneOrder()
        try expect(preferences.visibleScenes == [.current], "corrupt hidden preferences never leave an empty navigation row")

        let sessionKey = "RAYNTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: sessionKey)!
        defer { defaults.removePersistentDomain(forName: sessionKey) }
        let store = SettingsStore(defaults: defaults)
        _ = store.loadSettings()
        store.save(preferences)
        try expect(store.loadSettings() == preferences, "one-time migration respects later opt-in preferences")
        var places = SavedPlaces()
        let place = fixture.location
        var duplicate = place
        duplicate.id = UUID()
        var privatePlace = place
        privatePlace.id = SavedLocation.currentID
        privatePlace.latitude = 8
        places.select(place)
        places.select(duplicate)
        places.select(privatePlace)
        places.select(.currentPlaceholder)
        store.save(places)
        try expect(store.loadPlaces().locations == [place], "manual places deduplicate and exclude current coordinates and placeholders")
        places.remove(place)
        store.save(places)
        try expect(store.loadPlaces().selected == nil, "removing the final city leaves no dangling selection")

        let interval = DaylightInterval(sunrise: now, sunset: now.addingTimeInterval(36000))!
        try expect(interval.progress(at: now.addingTimeInterval(18000)) == 0.5 &&
                   interval.progress(at: now.addingTimeInterval(-1)) == 0 &&
                   interval.progress(at: now.addingTimeInterval(40_000)) == 1,
                   "solar dial respects both endpoints and midday")
        try expect(DaylightInterval(sunrise: nil, sunset: now) == nil &&
                   DaylightInterval(sunrise: now, sunset: now) == nil, "missing or reversed sun events cannot create an arc")
        let dark = SkyLight(elevation: -13, theme: .clearNight, cloudCover: 0)
        let dusk = SkyLight(elevation: 1, theme: .clearDay, cloudCover: 0)
        let rain = SkyLight(elevation: 1, theme: .rain, cloudCover: 100)
        try expect(dark.daylight == 0 && dusk.twilight > rain.twilight && rain.coolRain, "horizon depends on solar elevation and weather")
        let constant = PlotScale([2, 2, 2])
        try expect(constant.fraction(2) == 0.5 && constant.fraction(.nan) == 0, "flat charts stay finite and centered")
        try expect((-0.3).formattedTemperature(unit: .celsius) == "0" && 0.0.degrees(.fahrenheit) == "32°",
                   "temperature text avoids negative zero and respects units")
        let lunar = MoonPhaseCalculator.info(at: now)
        try expect(lunar.nextPhaseDate > now && (0...1).contains(lunar.illumination), "lunar diagram has bounded illumination and future phase")
        let clock24 = WeatherClock(timezoneIdentifier: "Asia/Shanghai", format: .twentyFourHour)
        let clock12 = WeatherClock(timezoneIdentifier: "Asia/Shanghai", format: .twelveHour)
        let locale = Locale(identifier: "en_US_POSIX")
        try expect(clock24.time(now, locale: locale) == "20:00" && clock12.time(now, locale: locale) == "8:00 PM",
                   "clock respects explicit 12/24-hour preference and city time zone")
        try expect(clock24.time(nil) == "—", "missing timestamps have an explicit placeholder")

        var player = RadarPlayback()
        player.replace(with: radar, autoplay: true)
        let first = player.request!
        try expect(player.displayedFrame == nil && player.readyToAdvance == nil,
                   "radar requires a draw receipt before labelling or playing its first frame")
        try expect(player.presented(first) && player.readyToAdvance == first, "valid draw unlocks playback")
        player.advance(after: first)
        let next = player.request!
        try expect(player.displayedFrame == first.frame && player.pending == next, "frame label stays on last drawn image during load")
        player.step(1)
        try expect(!player.presented(next), "rapid input discards a superseded frame receipt")
        let pending = player.request!
        player.timeout(pending)
        try expect(player.failed && !player.presented(pending), "late draws after timeout cannot restart playback")
        player.restart()
        try expect(player.request != pending && !player.presented(pending), "retry invalidates receipts even when the timestamp repeats")
        player.replace(with: .unavailable, autoplay: true)
        try expect(player.request == nil && !player.isPlaying, "empty radar timeline has no frame or timer")
    }

    private static func checkAlertReadingSections() throws {
        let first = "Heavy rain is expected overnight.\r\nTravel may be disrupted.\r\n\r\n"
        let second = "Follow local guidance."
        try expect(AlertTextLayout.sections(first + second) == [first, second],
                   "alert paragraphs preserve the provider's line endings and reading order")
        try expect(AlertTextLayout.sections(" \n\t\r\n").isEmpty,
                   "blank alert bodies do not introduce empty focus stops")

        let sentence = String(repeating: "rain ", count: 72) + "continues."
        let long = sentence + " " + String(repeating: "conditions ", count: 90)
        let pages = AlertTextLayout.sections(long)
        try expect(pages.first == sentence && pages.joined() == long,
                   "long alerts prefer sentence boundaries without discarding instructions")
        let lines = (1...44).map { "Station \($0)" }.joined(separator: "\n")
        let stops = AlertTextLayout.sections(lines)
        try expect(stops.joined() == lines && stops.allSatisfy { $0.split(whereSeparator: \.isNewline).count <= 9 },
                   "explicit short lines count toward the alert reading height")
        let unbroken = String(repeating: "雷雨👩🏽‍🚒e\u{301}🌧️", count: 450)
        let chunks = AlertTextLayout.sections(unbroken)
        try expect(chunks.count > 1 && chunks.joined().utf8.elementsEqual(unbroken.utf8)
                   && chunks.map(\.count).reduce(0, +) == unbroken.count
                   && chunks.allSatisfy { !$0.isEmpty && $0.count <= 324 },
                   "an unbroken multilingual alert splits at whole characters and preserves every byte")
    }
}

@MainActor private final class TestInstant {
    var value = ContinuousClock.now
    func elapse(_ seconds: Int) { value = value.advanced(by: .seconds(seconds)) }
}
