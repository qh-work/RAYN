import Foundation

extension CoreChecks {
    static func checkSessions(fixture: WeatherSnapshot, alerts: AlertSnapshot,
                              radar: RadarSnapshot, now: Date) async throws {
        let api = SessionAPI(forecast: fixture, radar: radar, alerts: alerts)
        let clock = WallTime(now)
        let coordinator = RefreshCoordinator(providers: WeatherProviderSuite(
            forecast: api, airQuality: api, radar: api, marine: api, alerts: api
        ))
        let session = WeatherSession(coordinator: coordinator, now: { clock.date })
        let first = fixture.location
        session.select(first)

        await api.suspend(.forecast)
        await api.suspend(.airQuality)
        session.refresh(RefreshPlan.initial)
        session.refresh([.radar], force: true)
        session.refresh(RefreshPlan.initial, force: true)
        try await eventually("waiting for forecast") { await api.isSuspended(.forecast) }
        let started = await api.counts
        try expect(started == [.forecast: 1] && session.snapshot == nil,
                   "duplicate starts coalesce and optional fetches wait for the first forecast")
        await api.resume(.forecast)
        try await eventually("waiting for optional data") {
            let pending = await api.isSuspended(.airQuality)
            return pending && session.snapshot?.radar.isAvailable == true && session.snapshot?.alerts.count == 1
        }
        try expect(session.snapshot?.airQuality == nil && session.isRefreshing,
                   "first paint and late radar request are independent of slow AQI")
        session.refresh([.forecast], force: true)
        try await eventually("waiting for forecast refresh") { !session.isRefreshing(.forecast) }
        await api.resume(.airQuality)
        await session.waitUntilIdle()
        try expect(session.snapshot?.radar == radar && session.snapshot?.airQuality?.europeanAQI == 38,
                   "concurrent source completions merge without losing a newer field")
        try expect(session.snapshot?.alerts == alerts.alerts, "forecast-only refresh retains current official messages")
        let joined = await api.counts
        try expect(joined[.forecast] == 2 && joined[.airQuality] == 1 && joined[.marine] == nil,
                   "unused marine coverage is deferred and optional requests stay single-flight")

        await api.fail([.airQuality, .alerts])
        session.refresh([.airQuality, .alerts], force: true)
        await session.waitUntilIdle()
        try expect(session.snapshot?.airQuality == nil && session.snapshot?.radar == radar,
                   "supplementary failure clears only its own values")
        try expect(session.snapshot?.alerts == alerts.alerts && session.snapshot?.alertAvailability == .unavailable,
                   "an alert outage is distinct from all-clear and retains unexpired warnings")
        await api.fail([])
        clock.date = now.addingTimeInterval(119)
        session.refresh(RefreshPlan.initial)
        await session.waitUntilIdle()
        try expect(session.failures == [.airQuality, .alerts], "failed forced refresh respects independent backoff")
        clock.date = now.addingTimeInterval(120)
        session.refresh(RefreshPlan.initial)
        await session.waitUntilIdle()
        try expect(session.failures.isEmpty && session.snapshot?.airQuality != nil,
                   "supplementary recovery does not wait for the forecast deadline")
        let recovered = await api.counts
        try expect(recovered[.forecast] == 2, "independent retry does not redownload a fresh forecast")

        var clear = alerts
        clear.alerts = []
        clear.checkedAt = clock.date
        await api.setAlerts(clear)
        session.refresh([.alerts], force: true)
        await session.waitUntilIdle()
        try expect(session.snapshot?.alerts.isEmpty == true, "explicit official all-clear removes previous alerts")

        await api.fail([.forecast])
        session.refresh([.forecast], force: true)
        await session.waitUntilIdle()
        try expect(session.snapshot == nil && session.failures == [.forecast],
                   "same-city forecast failure cannot republish stale weather")
        let failedCount = await api.counts
        session.refresh(RefreshPlan.all)
        await session.waitUntilIdle()
        let heldCount = await api.counts
        try expect(failedCount == heldCount && session.snapshot == nil, "failed startup has no fallback or premature retry")

        var other = first
        other.id = UUID()
        other.latitude = 34
        session.select(other)
        session.refresh(RefreshPlan.initial)
        await session.waitUntilIdle()
        let changed = await api.counts
        try expect(changed[.forecast] == (heldCount[.forecast] ?? 0) + 1 && session.snapshot == nil,
                   "city switch resets deadlines and cannot accept the prior city's snapshot")
        try expect(changed[.airQuality] == heldCount[.airQuality],
                   "failed startup never launches supplementary requests")

        await api.fail([])
        session.select(first)
        await api.suspend(.forecast)
        session.refresh(RefreshPlan.initial)
        try await eventually("waiting for the old city's request") { await api.isSuspended(.forecast) }
        let old = Task { await session.waitUntilIdle() }
        await Task.yield()
        session.select(other)
        session.select(first)
        session.refresh([.forecast])
        await session.waitUntilIdle()
        let latest = session.snapshot
        await api.resume(.forecast)
        await old.value
        try await eventually("waiting for uncooperative adapter") { await api.resumed }
        try expect(latest != nil && session.snapshot == latest,
                   "A → B → A rejects a late, uncancellable reply with the same location ID")

        await api.suspend(.radar)
        session.refresh([.radar])
        try await eventually("waiting for radar") { await api.isSuspended(.radar) }
        session.cancelRequests()
        await api.resume(.radar)
        try await eventually("waiting for discarded radar task") { await api.resumed }
        try expect(!session.isRefreshing && session.snapshot?.radar.isAvailable == false,
                   "background cancellation does not publish a late radar response")

        // Fresh forecast, expired alerts: dropping a message does not
        // depend on another successful provider fetch.
        await api.setAlerts(alerts)
        session.refresh([.alerts], force: true)
        await session.waitUntilIdle()
        try expect(session.snapshot?.alerts.count == 1, "active alert is visible before expiry")
        clock.date = now.addingTimeInterval(7_200)
        session.refresh([.marine])
        await session.waitUntilIdle()
        try expect(session.snapshot?.alerts.isEmpty == true, "warning removed exactly at its expiry")

        try await checkSupplementaryExpiry(fixture: fixture, alerts: alerts, radar: radar, now: now)
        try await checkHourlyExpiry(fixture: fixture, radar: radar, now: now)
        try await checkLocationPermission(fixture: fixture, alerts: alerts, radar: radar)
    }

    private static func checkLocationPermission(fixture: WeatherSnapshot, alerts: AlertSnapshot,
                                                radar: RadarSnapshot) async throws {
        let api = SessionAPI(forecast: fixture, radar: radar, alerts: alerts)
        let coordinator = RefreshCoordinator(providers: WeatherProviderSuite(
            forecast: api, airQuality: api, radar: api, marine: api, alerts: api
        ))
        let service = LocationPermissionStub()
        let app = AppState(refreshCoordinator: coordinator, locationService: service, settingsStore: SettingsStore(defaults: nil))
        app.start()
        defer { app.setActive(false) }

        app.chooseCurrentLocation()
        try await eventually("waiting for denied access") { !app.isRefreshing }
        let counts = await api.counts
        try expect(app.locationDeniedWithoutFallback && app.dataState == .unavailable && counts.isEmpty,
                   "denied permission with no city is distinct from a failed weather request")

        app.setActive(false)
        service.result = .success(fixture.location)
        app.setActive(true)
        try await eventually("waiting for permission recovery") { !app.isRefreshing }
        try expect(!app.locationFailed && app.settings.useCurrentLocation &&
                   app.snapshot?.location == fixture.location.approximateDeviceLocation,
                   "restoring permission in system settings recovers the device forecast on return")

        service.result = .failure(.unavailable)
        app.chooseCurrentLocation()
        try await eventually("waiting for a transient positioning error") { !app.isRefreshing }
        try expect(app.locationFailed && !app.locationDeniedWithoutFallback && app.weather.location == nil,
                   "a temporary positioning failure still offers a retry")

        service.result = .failure(.authorizationDenied)
        app.refresh(force: true)
        try await eventually("waiting for the new permission status") { !app.isRefreshing }
        try expect(app.locationDeniedWithoutFallback, "a retry respects a newly denied location permission")
        app.chooseLocation(fixture.location)
        await app.weather.waitUntilIdle()
        try expect(!app.locationFailed && !app.settings.useCurrentLocation && app.snapshot?.location == fixture.location,
                   "manual selection after a denial clears the notice and loads the chosen city")

        app.chooseCurrentLocation()
        try await eventually("waiting for the saved city") { !app.isRefreshing }
        try expect(app.locationFailed && !app.locationDeniedWithoutFallback && app.snapshot?.location == fixture.location,
                   "denied access does not block a saved city's forecast")
    }

    private static func checkHourlyExpiry(fixture: WeatherSnapshot, radar: RadarSnapshot, now: Date) async throws {
        let clock = WallTime(now.addingTimeInterval(3_599))
        var wet = fixture
        wet.fetchedAt = clock.date
        for index in wet.hourly.indices.dropFirst() { wet.hourly[index].precipitationProbability = 0 }
        let clear = AlertSnapshot(alerts: [], availability: .available, checkedAt: clock.date)
        let api = SessionAPI(forecast: wet, radar: radar, alerts: clear)
        let session = WeatherSession(coordinator: RefreshCoordinator(providers: WeatherProviderSuite(
            forecast: api, airQuality: api, radar: api, marine: api, alerts: api
        )), now: { clock.date })
        session.select(fixture.location)
        session.refresh([.forecast])
        await session.waitUntilIdle()
        try expect(session.snapshot?.summary.hasAlert == true, "the current hour can carry a precipitation advisory")
        clock.date = clock.date.addingTimeInterval(1)
        session.prepareForForeground()
        let calls = await api.counts
        try expect(session.snapshot?.summary.hasAlert == false && calls == [.forecast: 1],
                   "resuming after the hour expires a spent advisory without a network refresh")
    }

    private static func checkSupplementaryExpiry(fixture: WeatherSnapshot, alerts: AlertSnapshot,
                                                 radar: RadarSnapshot, now: Date) async throws {
        let clear = AlertSnapshot(alerts: [], availability: .available, checkedAt: now)
        let api = SessionAPI(forecast: fixture, radar: radar, alerts: clear)
        let clock = WallTime(now)
        let session = WeatherSession(coordinator: RefreshCoordinator(providers: WeatherProviderSuite(
            forecast: api, airQuality: api, radar: api, marine: api, alerts: api
        )), now: { clock.date })
        session.select(fixture.location)
        session.refresh(RefreshPlan.all)
        await session.waitUntilIdle()

        clock.date = now.addingTimeInterval(RefreshSource.alerts.refreshInterval - 1)
        session.refresh(RefreshPlan.additional(for: .radar))
        try expect(!session.isRefreshing && session.snapshot?.radar == radar &&
                   session.snapshot?.marine != nil && session.snapshot?.alertAvailability == .available,
                   "reopening a scene within its deadline reuses every fresh source")
        clock.date = clock.date.addingTimeInterval(1)
        var warning = alerts
        warning.checkedAt = clock.date
        await api.setAlerts(warning)
        session.refresh(RefreshPlan.additional(for: .airQuality))
        try expect(session.isRefreshing(.alerts) && session.snapshot?.alertAvailability == nil &&
                   session.snapshot?.airQuality != nil,
                   "navigation replaces an expired all-clear with a pending check without blanking fresh AQI")
        await session.waitUntilIdle()

        clock.date = now.addingTimeInterval(RefreshSource.radar.refreshInterval)
        await api.fail([.alerts])
        session.refresh(RefreshPlan.initial.union(RefreshPlan.additional(for: .radar)))
        try expect(session.isRefreshing(.radar) && session.snapshot?.radar == radar,
                   "a running radar keeps its frame while the periodic update is pending")
        session.refresh(RefreshPlan.additional(for: .current))
        session.refresh(RefreshPlan.additional(for: .radar))
        try expect(session.snapshot?.radar.isAvailable == false && session.snapshot?.marine != nil &&
                   session.snapshot?.alerts == warning.alerts, "radar reentry drops a due frame and keeps active warnings")
        await session.waitUntilIdle()
        let counts = await api.counts
        try expect(counts[.radar] == 2 && session.snapshot?.radar == radar &&
                   session.snapshot?.alerts == warning.alerts && session.snapshot?.alertAvailability == .unavailable,
                   "reentry shares the pending radar update while a warning survives an alert outage")

        clock.date = now.addingTimeInterval(2 * RefreshSource.radar.refreshInterval)
        session.refresh(RefreshPlan.initial)
        await session.waitUntilIdle()
        try expect(session.snapshot?.radar.isAvailable == false && session.snapshot?.marine != nil,
                   "the next home poll evicts dormant radar without losing fresh marine readings")
        clock.date = now.addingTimeInterval(RefreshSource.marine.refreshInterval)
        session.refresh(RefreshPlan.initial.union(RefreshPlan.additional(for: .astronomy)))
        try expect(session.isRefreshing(.marine) && session.snapshot?.marine != nil &&
                   session.isRefreshing(.airQuality) && session.snapshot?.airQuality != nil,
                   "an uninterrupted refresh keeps current marine and AQI values while awaiting the network")
        session.refresh(RefreshPlan.additional(for: .astronomy))
        try expect(session.snapshot?.marine == nil && session.snapshot?.airQuality == nil &&
                   session.snapshot?.alerts == warning.alerts,
                   "a newly mounted view never shows expired marine or AQI values while requests are pending")
        await session.waitUntilIdle()
        try expect(session.snapshot?.marine != nil && session.snapshot?.airQuality != nil,
                   "fresh supplementary responses replace expired values after reentry")

        // Keep the forecast current while optional sources age in the background.
        clock.date = now.addingTimeInterval(2 * RefreshSource.marine.refreshInterval - 1)
        session.refresh([.forecast], force: true)
        await session.waitUntilIdle()
        clock.date = clock.date.addingTimeInterval(1)
        session.prepareForForeground()
        try expect(session.snapshot != nil && session.snapshot?.marine == nil && session.snapshot?.airQuality == nil &&
                   session.snapshot?.alerts == warning.alerts && session.snapshot?.alertAvailability == .unavailable,
                   "foreground expiry preserves a fresh forecast, outage status and unexpired warnings")
    }

    static func eventually(_ context: String, condition: @MainActor () async -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(4))
        while !(await condition()) {
            guard ContinuousClock.now < deadline else { throw Failed(message: "Timed out " + context) }
            await Task.yield()
        }
    }
}

@MainActor private final class WallTime {
    var date: Date
    init(_ date: Date) { self.date = date }
}

@MainActor private final class LocationPermissionStub: CurrentLocationProviding {
    var result: Result<SavedLocation, LocationServiceError> = .failure(.authorizationDenied)

    func currentLocation() async throws -> SavedLocation { try result.get() }
}

private actor SessionAPI: ForecastProvider, AirQualityProvider, RadarProvider, MarineWeatherProvider, WeatherAlertProvider {
    nonisolated let dataAttributions: [DataAttribution] = []
    private var forecast: WeatherSnapshot
    private let radar: RadarSnapshot
    private var alerts: AlertSnapshot
    private var failures: Set<RefreshSource> = []
    private var hold: Set<RefreshSource> = []
    private var waiting: [RefreshSource: CheckedContinuation<Void, Never>] = [:]
    private(set) var counts: [RefreshSource: Int] = [:]
    private(set) var resumed = false

    init(forecast: WeatherSnapshot, radar: RadarSnapshot, alerts: AlertSnapshot) {
        self.forecast = forecast
        self.radar = radar
        self.alerts = alerts
    }

    func fail(_ sources: Set<RefreshSource>) { failures = sources }
    func setAlerts(_ alerts: AlertSnapshot) { self.alerts = alerts }
    func suspend(_ source: RefreshSource) { hold.insert(source); resumed = false }
    func isSuspended(_ source: RefreshSource) -> Bool { waiting[source] != nil }
    func resume(_ source: RefreshSource) { waiting.removeValue(forKey: source)?.resume() }

    private func call(_ source: RefreshSource) async throws -> Int {
        counts[source, default: 0] += 1
        let index = counts[source]!
        if hold.remove(source) != nil {
            // Deliberately ignore cancellation, just like a slow callback API.
            await withCheckedContinuation { waiting[source] = $0 }
            resumed = true
        }
        if failures.contains(source) { throw WeatherProviderError.invalidResponse }
        return index
    }

    func fetchForecast(for location: SavedLocation) async throws -> WeatherSnapshot {
        let number = try await call(.forecast)
        var result = forecast
        result.location = location
        result.current.temperature = Double(number)
        return result
    }
    func fetchAirQuality(for location: SavedLocation) async throws -> AirQualitySnapshot {
        _ = try await call(.airQuality)
        return AirQualitySnapshot(europeanAQI: 38, pm25: 11, pm10: 19, ozone: 36, nitrogenDioxide: 24,
                                  sulphurDioxide: 5, carbonMonoxide: 420, updatedAt: forecast.updatedAt)
    }
    func fetchRadar(for location: SavedLocation) async throws -> RadarSnapshot {
        _ = try await call(.radar)
        return radar
    }
    func fetchMarineWeather(for location: SavedLocation) async throws -> MarineSnapshot? {
        _ = try await call(.marine)
        return MarineSnapshot(waveHeight: 1, waveDirection: nil, wavePeriod: nil,
                              windWaveHeight: nil, swellWaveHeight: nil, updatedAt: forecast.updatedAt)
    }
    func fetchAlerts(for location: SavedLocation) async throws -> AlertSnapshot {
        _ = try await call(.alerts)
        return alerts
    }
}
