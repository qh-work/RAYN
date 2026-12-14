import Foundation
import Observation

/// All state for one selected location. There is at most one request per
/// source. A new place or background transition cancels the entire session's
/// work, even when an adapter ignores cancellation and completes later.
@Observable @MainActor
final class WeatherSession {
    private(set) var location: SavedLocation?
    private(set) var snapshot: WeatherSnapshot? {
        didSet {
            if (oldValue == nil) != (snapshot == nil) { onAvailabilityChange?(snapshot != nil) }
        }
    }
    private(set) var failures: Set<RefreshSource> = []
    @ObservationIgnored var onAvailabilityChange: ((Bool) -> Void)?

    private let coordinator: RefreshCoordinator
    private let now: () -> Date
    private var requests: [RefreshSource: Task<Void, Never>] = [:]
    @ObservationIgnored private var schedules: [RefreshSource: RefreshSchedule] = [:]
    @ObservationIgnored private var afterForecast: Set<RefreshSource> = []
    @ObservationIgnored private var alertsUseForecast = false

    var isRefreshing: Bool { !requests.isEmpty }
    var dataAttributions: [DataAttribution] { coordinator.dataAttributions }

    init(coordinator: RefreshCoordinator = RefreshCoordinator(), now: @escaping () -> Date = Date.init) {
        self.coordinator = coordinator
        self.now = now
    }

    isolated deinit {
        for task in requests.values { task.cancel() }
    }

    func isRefreshing(_ source: RefreshSource) -> Bool {
        requests[source] != nil || (requests[.forecast] != nil &&
            (afterForecast.contains(source) || (source == .alerts && alertsUseForecast)))
    }

    func select(_ location: SavedLocation?) {
        cancelRequests()
        schedules.removeAll()
        failures.removeAll()
        alertsUseForecast = false
        self.location = location
        snapshot = nil
    }

    func selectIfNeeded(_ place: SavedLocation) {
        guard let current = location, current.matchesSelection(place) else { return select(place) }
        guard current.countryCode != place.countryCode || current.administrativeCode != place.administrativeCode else { return }
        // A newly supplied code can change the regional radar and alert
        // sources. Never publish an old coverage result in that case.
        guard USWeatherCoverage.includes(current) == USWeatherCoverage.includes(place) else { return select(place) }
        location = place
        snapshot?.location.countryCode = place.countryCode
        snapshot?.location.administrativeCode = place.administrativeCode
    }

    /// A short interruption keeps the current frame. A long suspension must
    /// not bring back yesterday's forecast with a live badge during loading.
    func prepareForForeground() {
        guard snapshot != nil else { return }
        let date = now()
        if schedules[.forecast]?.isDue(at: date) == true {
            select(location)
        } else {
            expireCachedFields(at: date)
        }
    }

    func cancelRequests() {
        for task in requests.values { task.cancel() }
        requests.removeAll()
        afterForecast.removeAll()
    }

    func refresh(_ sources: Set<RefreshSource>, force: Bool = false) {
        guard let location else { return }
        let date = now()
        var plan = sources
        // Navigation sends only RefreshPlan.additional, possibly empty.
        // Recheck the shared feeds too if a scene opens between timer ticks.
        if !force, sources.isDisjoint(with: RefreshPlan.initial), snapshot != nil {
            expireCachedFields(at: date)
            for source in [RefreshSource.airQuality, .alerts] where schedules[source]?.isDue(at: date) == true {
                plan.insert(source)
            }
        } else if sources.isSuperset(of: RefreshPlan.initial) {
            // Keep the mounted scene stable during a routine update. A
            // dormant radar or marine feed must not follow it indefinitely.
            expireCachedFields(at: date, keeping: sources)
        } else {
            // A targeted retry must not disrupt an unrelated visible scene.
            expireCachedFields(at: date, keeping: RefreshPlan.all)
        }
        guard !plan.isEmpty else { return }

        // Without a forecast there is no UI to receive supplementary data.
        // Queue only intent. A failed forecast never spends optional requests
        // or advances their deadlines. A late scene selection joins the plan.
        if snapshot == nil {
            afterForecast.formUnion(plan.subtracting([.forecast]))
            start(.forecast, for: location, force: force, at: date)
        } else if force, plan == [.alerts], alertsUseForecast {
            // Where the dedicated feed has no coverage, only refreshing
            // the forecast can retry its bundled WeatherKit alerts.
            start(.forecast, for: location, force: true, at: date)
        } else {
            for source in plan {
                start(source, for: location, force: force, at: date)
            }
        }
    }

    private func start(_ source: RefreshSource, for location: SavedLocation, force: Bool, at date: Date) {
        guard requests[source] == nil, force || schedules[source]?.isDue(at: date) != false else { return }
        requests[source] = Task { [weak self, coordinator] in
            let result: Result<WeatherUpdate, Error>
            do {
                result = .success(try await coordinator.fetch(source, for: location, force: force))
            } catch {
                result = .failure(error)
            }
            // Check the task, not just the location ID. A → B → A can have
            // two outstanding requests with the same ID and coordinates.
            guard !Task.isCancelled, let self,
                  self.location?.matchesSelection(location) == true else { return }
            self.complete(source, result: result)
        }
    }

    private func complete(_ source: RefreshSource, result: Result<WeatherUpdate, Error>) {
        requests[source] = nil
        let date = now()
        switch result {
        case .success(let update):
            failures.remove(source)
            schedules[source, default: RefreshSchedule()].recordSuccess(source, at: date)
            apply(update, at: date)
            if source == .forecast, !afterForecast.isEmpty {
                let pending = afterForecast
                afterForecast.removeAll()
                refresh(pending)
            }
        case .failure:
            failures.insert(source)
            schedules[source, default: RefreshSchedule()].recordFailure(at: date)
            var next = snapshot
            switch source {
            case .forecast:
                // Recovery must rebuild every field, even if AQ or radar
                // succeeded seconds before the forecast failed.
                cancelRequests()
                next = nil
                schedules = schedules.filter { $0.key == .forecast }
                failures = [.forecast]
            case .airQuality: next?.airQuality = nil
            case .radar: next?.radar = .unavailable
            case .marine: next?.marine = nil
            case .alerts:
                next?.alertAvailability = .unavailable
                next?.alertsCheckedAt = date
                next?.alertSource = coordinator.alertSource
            }
            publish(next, at: date)
        }
    }

    private func apply(_ update: WeatherUpdate, at date: Date) {
        var next = snapshot
        switch update {
        case .forecast(var forecast):
            // A same-city request may have started before the code was added.
            forecast.location.countryCode = location?.countryCode ?? forecast.location.countryCode
            forecast.location.administrativeCode = location?.administrativeCode ?? forecast.location.administrativeCode
            if let previous = snapshot {
                forecast.airQuality = previous.airQuality
                forecast.marine = previous.marine
                forecast.radar = previous.radar
                if let availability = forecast.alertAvailability, let checkedAt = forecast.alertsCheckedAt,
                   Self.acceptsAlerts(availability, checkedAt: checkedAt, over: previous) {
                    if availability != .available, forecast.alerts.isEmpty { forecast.alerts = previous.alerts }
                } else {
                    forecast.alerts = previous.alerts
                    forecast.alertAvailability = previous.alertAvailability
                    forecast.alertsCheckedAt = previous.alertsCheckedAt
                    forecast.alertSource = previous.alertSource
                    forecast.lastAlertEndedAt = previous.lastAlertEndedAt
                }
            }
            next = forecast
        case .airQuality(let air): next?.airQuality = air
        case .marine(let marine): next?.marine = marine
        case .radar(let radar): next?.radar = radar
        case .alerts(let value):
            guard let previous = snapshot else { return }
            alertsUseForecast = value.availability == .unsupported &&
                (previous.alertAvailability == .available || previous.alertAvailability == .unavailable)
            if Self.acceptsAlerts(value.availability, checkedAt: value.checkedAt, over: previous) {
                if value.availability == .available || !value.alerts.isEmpty { next?.alerts = value.alerts }
                next?.alertAvailability = value.availability
                next?.alertsCheckedAt = value.checkedAt
                next?.alertSource = value.source
                next?.lastAlertEndedAt = value.lastAlertEndedAt
            }
        }
        publish(next, at: date)
    }

    // The forecast can contain alerts too. Neither an unsupported source
    // nor a late all-clear can supersede a newer official warning.
    private static func acceptsAlerts(_ availability: AlertAvailability, checkedAt: Date,
                                      over previous: WeatherSnapshot) -> Bool {
        guard let prior = previous.alertAvailability, prior != .unsupported else { return true }
        return availability != .unsupported && checkedAt >= (previous.alertsCheckedAt ?? .distantPast)
    }

    private func expireCachedFields(at date: Date, keeping visible: Set<RefreshSource> = []) {
        guard var next = snapshot else { return }
        func expired(_ source: RefreshSource) -> Bool {
            !visible.contains(source) && schedules[source]?.isDue(at: date) == true
        }
        if expired(.radar) { next.radar = .unavailable }
        if expired(.marine) { next.marine = nil }
        if expired(.airQuality) { next.airQuality = nil }
        // An empty result is valid only until its next check. Warnings
        // keep their own individual expiry, including during an outage.
        // Bundled alerts follow the forecast deadline instead.
        if expired(.alerts), !alertsUseForecast, next.alertAvailability == .available,
           next.alerts.allSatisfy({ $0.endDate <= date }) {
            next.alertAvailability = nil
        }
        // A rolling advisory can expire before any source is due. Rebuild
        // the text on resume and timer ticks, publishing only actual changes.
        publish(next, at: date)
    }

    private func publish(_ next: WeatherSnapshot?, at date: Date) {
        guard var next else {
            if snapshot != nil { snapshot = nil }
            return
        }
        // An expired warning by itself is not a fresh all-clear.
        if let ended = next.alerts.map(\.endDate).max(), ended <= date {
            next.lastAlertEndedAt = ended
        }
        next.alerts.removeAll { $0.endDate <= date }
        next.summary = WeatherSummaryBuilder.make(from: next, at: date)
        // One write per source completion keeps the data and its text atomic.
        if snapshot != next { snapshot = next }
    }

    /// A deterministic join for callers that need the entire requested plan,
    /// including work admitted after first paint. Views never wait on it.
    func waitUntilIdle() async {
        while let request = requests.values.first { await request.value }
    }
}
