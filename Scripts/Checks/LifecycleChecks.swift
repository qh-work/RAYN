import Foundation

extension CoreChecks {
    static func checkLifecycle(fixture: WeatherSnapshot, now: Date) async throws {
        try checkDetailRotation()
        try checkLocationPreferences()
        try await checkLocationLifecycle(fixture)
        try await checkAlertLifecycle(fixture, now: now)
        try await checkLocationPayloads()
        try checkPolarForecast()
    }

    private static func checkPolarForecast() throws {
        let location = SavedLocation(name: "Tromsø", administrativeArea: "Troms", country: "Norway",
                                     latitude: 69.66, longitude: 18.95, timezoneIdentifier: "Europe/Oslo")
        var wire = ForecastFixture(zone: location.timezoneIdentifier, epoch: 1_797_179_400)
        guard let midnight = wire.daily["time"] as? [Int] else { throw Failed(message: "missing day fixture") }
        wire.current["uv_index"] = NSNull()
        wire.current["is_day"] = 0
        wire.hourly["uv_index"] = [0]
        wire.daily["sunrise"] = midnight
        wire.daily["sunset"] = midnight
        wire.daily["daylight_duration"] = Array(repeating: 0, count: 10)
        wire.daily["moonrise"] = [1_797_165_367]
        func project(_ sample: ForecastFixture) throws -> WeatherSnapshot {
            let payload = try JSONDecoder().decode(OpenMeteoForecastPayload.self, from: sample.data())
            return try OpenMeteoForecastProvider().makeSnapshot(from: payload, location: location)
        }
        let night = try project(wire)
        try expect(night.current.uvIndex == nil && night.hourly.first?.uvIndex == 0 && night.current.moonrise != nil,
                   "polar night preserves missing current UV separately from a valid hourly zero and moonrise")
        try expect(night.current.sunrise == nil && night.current.sunset == nil &&
                   night.daily.allSatisfy { $0.daylight == 0 && $0.sunrise == nil && $0.sunset == nil },
                   "polar night never displays two phantom midnight solar events")
        wire.current["is_day"] = 1
        wire.current["uv_index"] = 1.75
        wire.daily["daylight_duration"] = Array(repeating: 86_400, count: 10)
        wire.daily["sunset"] = midnight.map { $0 + 86_400 }
        let day = try project(wire)
        try expect(day.current.uvIndex == 1.75 &&
                   day.daily.allSatisfy { $0.daylight == 86_400 && $0.sunrise == nil && $0.sunset == nil },
                   "midnight sun preserves UV and 24-hour daylight without inventing sunrise or sunset")
        wire.daily["daylight_duration"] = [43_200]
        wire.daily["sunset"] = [midnight[0] + 43_200]
        let regular = try project(wire)
        try expect(regular.current.sunrise == regular.daily[0].date && regular.current.sunset != nil,
                   "a genuine midnight sunrise on a partial daylight day remains visible")
        var rejected = 0
        for field in ["uv_index", "wind_gusts_10m"] {
            var damaged = wire
            damaged.current[field] = -1
            do { _ = try project(damaged) }
            catch WeatherProviderError.invalidResponse { rejected += 1 }
        }
        try expect(rejected == 2, "accepting missing UV never permits negative UV or gusts")
    }

    private static func checkDetailRotation() throws {
        var instant = ContinuousClock.now
        var settings = AppSettings()
        settings.automaticRotation = true
        settings.rotationSeconds = 8
        let navigator = BroadcastNavigator(settings: settings, now: { instant })
        navigator.setActive(true)
        defer { navigator.setActive(false) }
        navigator.select(.airQuality)
        instant = instant.advanced(by: .seconds(40))
        navigator.processDeadlines()
        try expect(navigator.scene == .airQuality, "rotation waits for the user to exit air quality")
        navigator.select(navigator.home)
        instant = instant.advanced(by: .seconds(7))
        navigator.processDeadlines()
        try expect(navigator.scene == navigator.home, "returning home gives a full reading interval")
        instant = instant.advanced(by: .seconds(1))
        navigator.processDeadlines()
        try expect(navigator.scene == .hourly, "automatic rotation resumes after returning home")
        navigator.togglePause()
        settings.automaticRotation = false
        navigator.configure(settings)
        settings.automaticRotation = true
        navigator.configure(settings)
        try expect(!navigator.isPaused, "a previous pause cannot silently disable a new rotation session")
    }

    private static func checkLocationPreferences() throws {
        let suite = "RAYNUpgrade." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SettingsStore(defaults: defaults)
        try expect(!AppSettings().useCurrentLocation && !store.loadSettings().useCurrentLocation,
                   "fresh preferences do not authorize device location")
        func upgrade(_ raw: String) -> AppSettings {
            defaults.removeObject(forKey: "RAYN.locationPriorityMigration")
            defaults.removeObject(forKey: "RAYN.automaticRotationOptInMigration")
            defaults.set(Data(raw.utf8), forKey: "RAYN.settings")
            return store.loadSettings()
        }
        let manual = upgrade(#"{"useCurrentLocation":false,"automaticRotation":true,"hiddenScenes":["current"]}"#)
        try expect(!manual.useCurrentLocation && manual.automaticRotation && manual.hiddenScenes == [.current] &&
                   store.loadSettings() == manual, "missing migration markers never override a manual city or rotation opt-in")
        let automatic = upgrade(#"{"useCurrentLocation":true,"temperatureUnit":"future","clockFormat":"twelveHour"}"#)
        try expect(automatic.useCurrentLocation && automatic.clockFormat == .twelveHour &&
                   store.loadSettings() == automatic, "upgrades retain explicit device opt-in across an unknown display option")
        let badFlags = ["{}", "corrupt", #"{"useCurrentLocation":"true"}"#,
                        #"{"useCurrentLocation":null}"#, #"{"useCurrentLocation":1}"#]
        try expect(badFlags.allSatisfy { !upgrade($0).useCurrentLocation && !store.loadSettings().useCurrentLocation },
                   "missing or corrupted location flags cannot grant consent on upgrade or relaunch")
        let damaged = upgrade(#"{"useCurrentLocation":[],"temperatureUnit":"fahrenheit","automaticRotation":true}"#)
        try expect(!damaged.useCurrentLocation && damaged.temperatureUnit == .fahrenheit && damaged.automaticRotation,
                   "a damaged location flag does not erase other valid preferences")
    }

    private static func checkLocationLifecycle(_ fixture: WeatherSnapshot) async throws {
        let suite = "RAYNLifecycle." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SettingsStore(defaults: defaults)
        let service = LocationProbe()
        let api = LifecycleProviders(fixture)
        let app = AppState(refreshCoordinator: api.coordinator, locationSearchProvider: api,
                           locationService: service, settingsStore: store)
        app.setActive(false)
        app.start()
        app.start()
        try expect(!app.isRefreshing && service.pending.isEmpty, "inactive startup does not prompt for location")
        app.setActive(true)
        defer { app.setActive(false) }
        app.refresh(force: true)
        await Task.yield()
        let startupRequests = await api.requestedLocations
        try expect(!app.settings.useCurrentLocation && app.weather.location == nil && !app.isRefreshing &&
                   service.pending.isEmpty && startupRequests.isEmpty,
                   "first foreground and refresh wait for a city choice without prompting or contacting providers")
        app.chooseCurrentLocation()
        try await eventually("waiting for a single permission request") { service.pending.count == 1 }
        app.chooseCurrentLocation()
        await Task.yield()
        try expect(service.pending.count == 1, "repeat selection cannot restart a pending location prompt")
        try expect(app.dataState == .locating && app.snapshot == nil, "permission request has a visible loading state")

        let saved = fixture.location
        var current = saved
        current.id = SavedLocation.currentID
        current.latitude = 40.718635
        current.longitude = -74.006745
        current.isFavorite = false
        var grid = current
        grid.latitude = 40.72
        grid.longitude = -74.01
        try expect(current.approximateDeviceLocation == grid && grid.approximateDeviceLocation == grid &&
                   SavedLocation.roundedDeviceCoordinate(-33.86212) == -33.86 &&
                   SavedLocation.roundedDeviceCoordinate(179.9999) == 180,
                   "device coordinates round to a stable two-decimal grid in both hemispheres")
        app.chooseLocation(saved)
        await app.weather.waitUntilIdle()
        service.resolve(current)
        try await eventually("waiting for cancelled positioning") { service.completed == 1 }
        try expect(app.snapshot?.location == saved && !app.settings.useCurrentLocation,
                   "late device fix cannot override a city the user selected")

        var duplicate = saved
        duplicate.id = UUID()
        app.chooseLocation(duplicate)
        let requests = await api.forecasts
        try expect(app.snapshot?.location == saved && !app.isRefreshing && requests == [saved.id],
                   "choosing the same city preserves its frame and refresh deadline")
        try expect(app.dataAttributions.filter { $0 == .lunar }.count == 1,
                   "the lunar imagery credit is included once")

        app.showSettings = true
        app.search.search("cancel before dispatch")
        app.showSettings = false
        app.showSettings = true
        app.search.search("in flight")
        try await eventually("waiting for search") { await api.searchPending }
        app.showSettings = false
        await api.finishSearch()
        try await eventually("waiting for cancelled search") { await api.searchCompleted }
        let queries = await api.queries
        try expect(app.search.state == .idle && queries == ["in flight"],
                   "dismissing settings cancels queued searches and discards late results")

        app.chooseCurrentLocation()
        try await eventually("waiting for current location") { !service.pending.isEmpty }
        service.resolve(current)
        try await eventually("waiting for live current weather") { app.snapshot?.location == grid }
        await app.weather.waitUntilIdle()
        let requested = await api.requestedLocations
        try expect(requested.contains(grid) && requested.contains(saved) &&
                   requested.allSatisfy { $0 == grid || $0 == saved },
                   "forecast and supplementary providers receive coarse device fixes and unchanged manual cities")
        try expect(store.loadPlaces().locations == [saved] && store.loadSettings().useCurrentLocation,
                   "using the device location never persists its coordinates")
        app.setActive(false)
        service.canReuseCurrentLocation = false
        app.setActive(true)
        try expect(app.weather.location == nil && app.snapshot == nil,
                   "revoking permission discards the old fix before the next refresh")
        try await eventually("waiting for authorization check") { !service.pending.isEmpty }
        service.resolve(nil)
        try await eventually("waiting for saved fallback") { app.snapshot?.location == saved }
        await app.weather.waitUntilIdle()
        try expect(app.locationFailed && app.settings.useCurrentLocation,
                   "a denied location uses only the saved fallback without changing preferences")

        app.setActive(false)
        service.canReuseCurrentLocation = true
        app.setActive(true)
        try await eventually("waiting for retried positioning") { !service.pending.isEmpty }
        var settings = app.settings
        settings.useCurrentLocation = false
        app.applySettings(settings)
        service.resolve(current)
        try await eventually("waiting for cancelled fallback retry") { service.completed == 4 }
        try expect(app.snapshot?.location == saved && !app.locationFailed && !app.isRefreshing,
                   "disabling location cancels a resumed lookup without blanking the saved city")
        app.removeFavorite(saved)
        try expect(app.dataState == .unavailable && app.weather.location == nil && !app.isRefreshing,
                   "removing the final manual city does not trigger a location request")
        app.chooseCurrentLocation()
        try await eventually("waiting for positioning without a saved fallback") { !service.pending.isEmpty }
        service.resolve(nil)
        try await eventually("waiting for location failure") { app.locationFailed }
        try expect(app.dataState == .unavailable && app.weather.location == nil && !app.isRefreshing,
                   "denied positioning without a saved place never fetches placeholder weather")
        defaults.set(Data(#"{"useCurrentLocation":false,"temperatureUnit":"future"}"#.utf8), forKey: "RAYN.settings")
        try expect(!store.loadSettings().useCurrentLocation, "an unreadable display setting preserves location opt-out")
    }

    private static func checkAlertLifecycle(_ fixture: WeatherSnapshot, now: Date) async throws {
        let classifications = [#""messageType":"Alert""#, #""status":"Actual""#,
                               #""status":"Actual","messageType":"Other""#, #""status":"Actual","messageType":"Error""#]
        var rejected = 0
        for fields in classifications {
            let data = Data("""
            {"features":[{"id":"a","properties":{\(fields),"event":"Warning",
            "effective":"2026-08-30T10:00:00Z","expires":"2026-08-30T14:00:00Z"}}]}
            """.utf8)
            do {
                _ = try NWSAlertProvider.parse(data, at: now)
            } catch WeatherProviderError.invalidResponse { rejected += 1 }
        }
        try expect(rejected == classifications.count, "missing or unknown CAP classifications never produce an all-clear")

        var forecast = fixture
        forecast.alertAvailability = .available
        forecast.alertsCheckedAt = now
        forecast.alerts = [WeatherAlertItem(title: "Fixture", issuer: "Fixture", startDate: now,
                                            endDate: now.addingTimeInterval(60))]
        let api = LifecycleProviders(forecast)
        await api.setFeed(.available, at: now.addingTimeInterval(-1))
        var clock = now
        let session = WeatherSession(coordinator: api.coordinator, now: { clock })
        session.select(fixture.location)
        session.refresh([.forecast, .alerts])
        try expect(session.isRefreshing(.alerts) && !session.isRefreshing(.radar),
                   "the initial spinner is limited to requested sources")
        await session.waitUntilIdle()
        try expect(session.snapshot?.alerts == forecast.alerts && session.snapshot?.alertsCheckedAt == now,
                   "a late older all-clear cannot erase a newer forecast warning")
        await api.setFeed(.unsupported, at: now)
        session.refresh([.alerts], force: true)
        await session.waitUntilIdle()
        try expect(session.snapshot?.alertAvailability == .available,
                   "unsupported regional coverage preserves the forecast alert source")
        session.refresh([.alerts], force: true)
        await session.waitUntilIdle()
        let attempts = await api.forecasts
        try expect(attempts.count == 2, "retry targets the provider that can actually refresh bundled alerts")
        clock = now.addingTimeInterval(60)
        session.prepareForForeground()
        try expect(session.snapshot?.alerts.isEmpty == true, "foregrounding expires warnings without dropping fresh weather")
        clock = now.addingTimeInterval(RefreshSource.alerts.refreshInterval)
        session.refresh(RefreshPlan.additional(for: .daily))
        await session.waitUntilIdle()
        try expect(session.snapshot?.alertAvailability == .available && session.snapshot?.alertsCheckedAt == now,
                   "an unsupported regional feed cannot expire a still-current bundled alert check")
        clock = now.addingTimeInterval(AppConfiguration.weatherRefreshInterval)
        session.prepareForForeground()
        try expect(session.snapshot == nil && session.location == fixture.location,
                   "a long suspension cannot label an expired forecast as live")
    }

    private static func checkLocationPayloads() async throws {
        func provider(_ body: String) -> OpenMeteoLocationSearchProvider {
            OpenMeteoLocationSearchProvider(httpClient: StaticClient(data: Data(body.utf8)), includeLocalPlaces: false)
        }
        let empty = try await provider(#"{"generationtime_ms":0.3}"#).search(query: "none")
        try expect(empty.isEmpty, "a successful search with no matches stays empty")
        let badBodies = [#"{"error":true}"#, "{}", #"{"results":[{"name":"   ","latitude":3,"longitude":4,"timezone":"UTC"}]}"#]
        var rejected = 0
        for body in badBodies {
            do {
                _ = try await provider(body).search(query: "broken")
            } catch WeatherProviderError.invalidResponse { rejected += 1 }
        }
        try expect(rejected == badBodies.count, "geocoder errors and malformed places remain distinct from no matches")
    }
}

@MainActor
private final class LocationProbe: CurrentLocationProviding {
    var canReuseCurrentLocation = true
    var pending: [CheckedContinuation<SavedLocation, Error>] = []
    private(set) var completed = 0

    func currentLocation() async throws -> SavedLocation {
        defer { completed += 1 }
        return try await withCheckedThrowingContinuation { pending.append($0) }
    }

    func resolve(_ location: SavedLocation?) {
        let request = pending.removeFirst()
        if let location { request.resume(returning: location) }
        else { request.resume(throwing: LocationServiceError.authorizationDenied) }
    }
}

private actor LifecycleProviders: ForecastProvider, AirQualityProvider, RadarProvider, MarineWeatherProvider,
                                  WeatherAlertProvider, LocationSearchProvider {
    nonisolated let dataAttributions: [DataAttribution] = []
    nonisolated var coordinator: RefreshCoordinator {
        RefreshCoordinator(providers: WeatherProviderSuite(
            forecast: self, airQuality: self, radar: self, marine: self, alerts: self))
    }
    private let forecast: WeatherSnapshot
    private var feed = AlertSnapshot(alerts: [], availability: .unsupported, checkedAt: .distantPast)
    private var searchTask: CheckedContinuation<[SavedLocation], Never>?
    private(set) var forecasts: [UUID] = []
    private(set) var requestedLocations: [SavedLocation] = []
    private(set) var queries: [String] = []
    private(set) var searchCompleted = false
    var searchPending: Bool { searchTask != nil }

    init(_ forecast: WeatherSnapshot) { self.forecast = forecast }
    func setFeed(_ availability: AlertAvailability, at date: Date) {
        feed = AlertSnapshot(alerts: [], availability: availability, checkedAt: date)
    }
    func fetchForecast(for location: SavedLocation) async throws -> WeatherSnapshot {
        requestedLocations.append(location)
        forecasts.append(location.id)
        var value = forecast
        value.location = location
        return value
    }
    func fetchAirQuality(for location: SavedLocation) async throws -> AirQualitySnapshot {
        requestedLocations.append(location)
        throw WeatherProviderError.invalidResponse
    }
    func fetchRadar(for location: SavedLocation) async throws -> RadarSnapshot {
        requestedLocations.append(location)
        return .unavailable
    }
    func fetchMarineWeather(for location: SavedLocation) async throws -> MarineSnapshot? {
        requestedLocations.append(location)
        return nil
    }
    func fetchAlerts(for location: SavedLocation) async throws -> AlertSnapshot {
        requestedLocations.append(location)
        return feed
    }
    func search(query: String) async throws -> [SavedLocation] {
        queries.append(query)
        defer { searchCompleted = true }
        return await withCheckedContinuation { searchTask = $0 }
    }
    func finishSearch() {
        searchTask?.resume(returning: [forecast.location])
        searchTask = nil
    }
}
