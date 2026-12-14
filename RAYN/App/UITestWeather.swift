#if DEBUG
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The UI runner opts in separately from public-city screenshots. Feed the
/// normal weather session, including its selection, refresh and error paths.
struct UITestWeather: ForecastProvider, AirQualityProvider, WeatherAlertProvider,
                      RadarProvider, MarineWeatherProvider, LocationSearchProvider, HTTPClient {
    enum Scenario: String { case standard, solar, storm, alert, unavailable }
    let scenario: Scenario
    let now: Date

    static func requested(in environment: [String: String]) -> Scenario? {
        guard environment["RAYN_UI_TEST_WEATHER"] == "1",
              environment["RAYN_CAPTURE_LOCATION"] != nil else { return nil }
        return environment["RAYN_UI_TEST_SCENARIO"].flatMap(Scenario.init(rawValue:)) ?? .standard
    }

    private static let request = requested(in: ProcessInfo.processInfo.environment)
    static var isEnabled: Bool { request != nil }

    @MainActor static func makeAppState() -> AppState {
        guard let request else { return AppState() }
        let fixture = UITestWeather(scenario: request, now: .now)
        return AppState(refreshCoordinator: fixture.coordinator, locationSearchProvider: fixture,
                        locationService: NoDeviceLocation(), settingsStore: SettingsStore(defaults: nil))
    }

    var coordinator: RefreshCoordinator {
        RefreshCoordinator(providers: WeatherProviderSuite(
            forecast: self, airQuality: self, radar: self, marine: self, alerts: self
        ))
    }

    // Preserve the attribution controls without loading an external logo.
    var dataAttributions: [DataAttribution] { [.openMeteo, .wikidata] }

    private struct NoDeviceLocation: CurrentLocationProviding {
        var canReuseCurrentLocation: Bool { false }
        func currentLocation() async throws -> SavedLocation { throw LocationServiceError.authorizationDenied }
    }

    func search(query: String) async throws -> [SavedLocation] { ChinaPlaceSearch.bundled.search(query) }
    func data(for request: URLRequest) async throws -> Data { throw URLError(.notConnectedToInternet) }

    func fetchForecast(for location: SavedLocation) async throws -> WeatherSnapshot {
        guard scenario != .unavailable else { throw URLError(.notConnectedToInternet) }
        let calendar = WeatherClock(timezoneIdentifier: location.timezoneIdentifier, format: .twentyFourHour).calendar
        let midnight = calendar.startOfDay(for: now)
        let days = (0..<10).compactMap { calendar.date(byAdding: .day, value: $0, to: midnight) }
        let hours = (0..<242).map { midnight.addingTimeInterval(Double($0) * 3600) }
        let isDay = { (date: Date) in (6..<18).contains(calendar.component(.hour, from: date)) ? 1 : 0 }
        let temperatures = hours.map { 20 - 5 * cos(Double(calendar.component(.hour, from: $0)) * .pi / 12) }
        let current = OpenMeteoForecastPayload.CurrentPayload(
            time: now.timeIntervalSince1970, temperature: 21, relativeHumidity: 61,
            apparentTemperature: 22, dewPoint: 13, isDay: isDay(now), precipitation: 0,
            weatherCode: scenario == .storm ? 95 : 2, cloudCover: 42, pressure: 1013, windSpeed: 12,
            windDirection: 225, windGust: 19, visibility: 16_000, uvIndex: 3
        )
        let hourly = OpenMeteoForecastPayload.HourlyPayload(
            time: hours.map(\.timeIntervalSince1970), temperature: temperatures,
            apparentTemperature: temperatures.map { $0 + 1 },
            precipitationProbability: hours.indices.map { Double($0 % 5) * 10 },
            precipitation: hours.map { _ in 0 }, snowfall: hours.map { _ in 0 },
            weatherCode: hours.indices.map { $0 % 4 }, windSpeed: hours.indices.map { Double(8 + $0 % 8) },
            windDirection: hours.map { _ in 225 }, isDay: hours.map(isDay)
        )

        // Guarantee an event within the visible strip for the solar route
        // test. Its destination still depends on the actual local day.
        let event = now.addingTimeInterval(8_100)
        func solarTime(_ day: Date, sunrise: Bool) -> TimeInterval? {
            if scenario == .solar, calendar.isDate(day, inSameDayAs: event),
               (calendar.component(.hour, from: event) < 12) == sunrise { return event.timeIntervalSince1970 }
            return calendar.date(bySettingHour: sunrise ? 6 : 18, minute: 15, second: 0, of: day)?.timeIntervalSince1970
        }
        let daily = OpenMeteoForecastPayload.DailyPayload(
            time: days.map(\.timeIntervalSince1970), temperatureMax: days.indices.map { Double(25 + $0 % 3) },
            temperatureMin: days.indices.map { Double(14 - $0 % 3) }, weatherCode: days.indices.map { $0 % 4 },
            precipitationProbabilityMax: days.map { _ in 40 }, precipitationSum: days.map { _ in 0 },
            windSpeedMax: days.map { _ in 15 }, windGustMax: days.map { _ in 19 },
            sunrise: days.map { solarTime($0, sunrise: true) }, sunset: days.map { solarTime($0, sunrise: false) },
            uvIndexMax: days.map { _ in 5 }
        )
        let payload = OpenMeteoForecastPayload(timezone: location.timezoneIdentifier, current: current,
                                              hourly: hourly, daily: daily)
        var result = try OpenMeteoForecastProvider(httpClient: self)
            .makeSnapshot(from: payload, location: location, fetchedAt: now)
        result.source = "UI TEST"
        result.sourceAttributions = []
        return result
    }

    func fetchAirQuality(for location: SavedLocation) async throws -> AirQualitySnapshot {
        let start = floor(now.timeIntervalSince1970 / 3600) * 3600
        let firstHour = Date(timeIntervalSince1970: start)
        let hours: [AirQualityPoint] = (0..<24).map { index -> AirQualityPoint in
            let offset = Double(index)
            let readingTime = firstHour.addingTimeInterval(offset * 3600)
            let pollutants: [String: Double] = [
                "pm25": 8, "pm10": 16, "o3": 75, "no2": 9 + offset, "so2": 3, "co": 220
            ]
            return AirQualityPoint(time: readingTime, value: 30 + offset, concentrations: pollutants)
        }
        return AirQualitySnapshot(europeanAQI: 30, pm25: 8, pm10: 16, ozone: 75, nitrogenDioxide: 9,
                                  sulphurDioxide: 3, carbonMonoxide: 220, updatedAt: firstHour,
                                  fetchedAt: now, hourly: hours)
    }

    func fetchRadar(for location: SavedLocation) async throws -> RadarSnapshot {
        let frames = (0..<4).map { index in
            RadarFrame(timestamp: Int(now.timeIntervalSince1970) - (3 - index) * 600, source: "UI TEST")
        }
        return RadarSnapshot(frames: frames, selectedIndex: 3, isAvailable: true)
    }

    func fetchMarineWeather(for location: SavedLocation) async throws -> MarineSnapshot? {
        guard location.timezoneIdentifier == "America/Vancouver" else { return nil }
        return MarineSnapshot(waveHeight: 1.2, waveDirection: 245, wavePeriod: 7, windWaveHeight: 0.7,
                              swellWaveHeight: 0.6, updatedAt: now, fetchedAt: now)
    }

    func fetchAlerts(for location: SavedLocation) async throws -> AlertSnapshot {
        guard scenario == .alert else { return AlertSnapshot(alerts: [], availability: .available, checkedAt: now) }
        var alert = WeatherAlertItem(title: "UI TEST", issuer: "RAYN", startDate: now.addingTimeInterval(-3600),
                                     endDate: now.addingTimeInterval(3600), detailURL: "https://example.invalid/test")
        let paragraphs = (1...8).map { "段落\($0) " + String(repeating: "测试预警正文，检查长段落的换行与焦点。", count: 10) }
        // Make each focus stop distinguishable even when tvOS only
        // exposes the currently visible part of the scroll view.
        let unbroken = (1...140).map { "无空格连续文本\($0)" }.joined()
        alert.body = (paragraphs + [unbroken + " END"]).joined(separator: "\n\n")
        return AlertSnapshot(alerts: [alert], availability: .available, checkedAt: now)
    }
}
#endif
