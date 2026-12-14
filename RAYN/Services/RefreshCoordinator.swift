import Foundation

enum RefreshSource: String, CaseIterable, Sendable {
    case forecast, airQuality, radar, marine, alerts

    var refreshInterval: TimeInterval {
        switch self {
        case .forecast: return AppConfiguration.weatherRefreshInterval
        case .airQuality, .marine: return AppConfiguration.airQualityRefreshInterval
        case .radar: return AppConfiguration.radarRefreshInterval
        case .alerts: return 5 * 60
        }
    }
}

enum RefreshPlan {
    static let initial: Set<RefreshSource> = [.forecast, .airQuality, .alerts]
    static let all = Set(RefreshSource.allCases)

    static func additional(for scene: BroadcastScene) -> Set<RefreshSource> {
        switch scene {
        case .radar: return [.radar]
        case .astronomy: return [.marine]
        case .current, .hourly, .daily, .airQuality: return []
        }
    }
}

struct RetrySchedule: Equatable {
    static let delays: [TimeInterval] = [120, 300, 900]

    private(set) var failureCount = 0
    private(set) var retryAt: Date?

    @discardableResult
    mutating func recordFailure(at date: Date) -> Date {
        let index = min(failureCount, Self.delays.count - 1)
        failureCount += 1
        let next = date.addingTimeInterval(Self.delays[index])
        retryAt = next
        return next
    }

    mutating func recordSuccess() {
        failureCount = 0
        retryAt = nil
    }

    func isReady(at date: Date) -> Bool {
        guard let retryAt else { return true }
        return date >= retryAt
    }
}

/// One schedule per source in the currently selected location. A failed
/// forced refresh replaces the old success deadline with the retry deadline.
struct RefreshSchedule {
    private var retry = RetrySchedule()
    private var nextRefresh: Date?

    func isDue(at date: Date) -> Bool {
        retry.isReady(at: date) && (nextRefresh.map { $0 <= date } ?? true)
    }

    mutating func recordSuccess(_ source: RefreshSource, at date: Date) {
        retry.recordSuccess()
        nextRefresh = date.addingTimeInterval(source.refreshInterval)
    }

    mutating func recordFailure(at date: Date) {
        nextRefresh = nil
        retry.recordFailure(at: date)
    }
}

/// A response carries only the data it owns. Applying it to the current
/// snapshot at completion avoids stale read-modify-write races between
/// independent providers.
enum WeatherUpdate: Sendable {
    case forecast(WeatherSnapshot)
    case airQuality(AirQualitySnapshot)
    case radar(RadarSnapshot)
    case marine(MarineSnapshot?)
    case alerts(AlertSnapshot)
}

/// The API can return HTTP 200 for a response that is no longer current.
/// Reject a clock far outside its hourly window at the session boundary.
/// Older snapshots without a receipt timestamp are decoded but not hydrated
/// as live data by any production provider.
enum ObservationWindow {
    static func includes(_ observed: Date, received: Date?) -> Bool {
        guard let received else { return true }
        let elapsed = received.timeIntervalSince(observed)
        return (-300.0...7_200.0).contains(elapsed)
    }
}

/// Stateless provider dispatch. Only WeatherSession owns a place, deadlines,
/// in-flight tasks and the snapshot being presented to the user.
struct RefreshCoordinator: Sendable {
    private let providers: WeatherProviderSuite
    var dataAttributions: [DataAttribution] { providers.dataAttributions }
    var alertSource: String? { providers.alerts.dataAttributions.first?.title }

    init(providers: WeatherProviderSuite = RAYNProviderConfiguration.makeWeatherProviderSuite()) {
        self.providers = providers
    }

    func fetch(_ source: RefreshSource, for location: SavedLocation, force: Bool) async throws -> WeatherUpdate {
        try Task.checkCancellation()
        guard location.hasValidCoordinates, location.id != SavedLocation.currentPlaceholder.id else {
            throw WeatherProviderError.invalidResponse
        }
        let interval = RAYNPerformance.beginRefresh(force: force)
        defer { RAYNPerformance.endRefresh(interval) }

        switch source {
        case .forecast:
            let value = try await providers.forecast.fetchForecast(for: location)
            guard value.location.matchesSelection(location), !value.isOffline,
                  ObservationWindow.includes(value.updatedAt, received: value.fetchedAt) else {
                throw WeatherProviderError.invalidResponse
            }
            return .forecast(value)
        case .airQuality:
            let value = try await providers.airQuality.fetchAirQuality(for: location)
            guard ObservationWindow.includes(value.updatedAt, received: value.fetchedAt) else {
                throw WeatherProviderError.invalidResponse
            }
            return .airQuality(value)
        case .radar:
            return .radar(try await providers.radar.fetchRadar(for: location))
        case .marine:
            let value = try await providers.marine.fetchMarineWeather(for: location)
            if let value, !ObservationWindow.includes(value.updatedAt, received: value.fetchedAt) {
                throw WeatherProviderError.invalidResponse
            }
            return .marine(value)
        case .alerts:
            return .alerts(try await providers.alerts.fetchAlerts(for: location))
        }
    }
}
