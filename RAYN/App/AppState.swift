import Foundation
import Observation
#if os(tvOS)
import UIKit
#endif

enum WeatherDataState: Equatable {
    case waiting, locating, loading, live, unavailable
}

/// Composition root for tvOS. Each observable child owns a single lifecycle,
/// so a search result or refresh indicator need not invalidate every scene.
@Observable @MainActor
final class AppState {
    let weather: WeatherSession
    let navigator: BroadcastNavigator
    let search: LocationSearch
    private let locationService: CurrentLocationProviding
    private let store: SettingsStore
    private var places: SavedPlaces
    private(set) var settings: AppSettings
    private var locationFailure: LocationServiceError?
    private(set) var hasStarted = false
    var showSettings = false {
        didSet {
            navigator.setOverlay(.settings, presented: showSettings)
            if !showSettings { search.reset() }
        }
    }

    private var isActive = true
    private var locationTask: Task<Void, Never>?
    @ObservationIgnored private var refreshMonitor: Task<Void, Never>?
    #if DEBUG
    @ObservationIgnored private var captureTour: Task<Void, Never>?
    #endif

    init(
        refreshCoordinator: RefreshCoordinator = RefreshCoordinator(),
        locationSearchProvider: LocationSearchProvider = RAYNProviderConfiguration.makeLocationSearchProvider(),
        locationService: CurrentLocationProviding? = nil,
        settingsStore: SettingsStore? = nil
    ) {
        let environment = ProcessInfo.processInfo.environment
        #if DEBUG
        // An invalid public-city key must never fall through to a real
        // device location or the owner's saved cities in a screenshot.
        let captureRequested = environment["RAYN_CAPTURE_LOCATION"] != nil || environment["RAYN_CAPTURE_FAVORITES"] != nil
        let store = captureRequested ? SettingsStore(defaults: nil) : settingsStore ?? SettingsStore()
        var settings = store.loadSettings()
        if captureRequested { settings.useCurrentLocation = false }
        var capture = AppConfiguration.captureLocation(named: environment["RAYN_CAPTURE_LOCATION"])
        let favorites = AppConfiguration.captureLocations(namedList: environment["RAYN_CAPTURE_FAVORITES"])
        var saved = favorites.isEmpty ? store.loadPlaces() : SavedPlaces(locations: favorites)
        if let city = capture, let existing = saved.locations.first(where: { $0.hasSameCoordinates(as: city) }) {
            capture = saved.select(existing)
        }
        let keepControlsVisible = environment["RAYN_KEEP_CONTROLS_VISIBLE"] == "1"
        #else
        let store = settingsStore ?? SettingsStore()
        let settings = store.loadSettings()
        let saved = store.loadPlaces()
        let capture: SavedLocation? = nil
        let keepControlsVisible = false
        #endif
        let sceneArgument = CommandLine.arguments.first { $0.hasPrefix("--rayn-scene=") }?
            .split(separator: "=", maxSplits: 1).last.map(String.init)
        let initial = (environment["RAYN_INITIAL_SCENE"] ?? sceneArgument).flatMap(BroadcastScene.init(rawValue:))
        self.store = store
        self.places = saved
        self.settings = settings
        self.locationService = locationService ?? LocationService()
        self.search = LocationSearch(provider: locationSearchProvider)
        self.weather = WeatherSession(coordinator: refreshCoordinator)
        self.navigator = BroadcastNavigator(settings: settings, initial: initial, keepControlsVisible: keepControlsVisible)
        weather.select(capture ?? (settings.useCurrentLocation ? nil : saved.selected))
        weather.onAvailabilityChange = { [weak self] available in
            guard let self else { return }
            self.navigator.setActive(available && self.isActive && self.hasStarted)
        }
        navigator.onChange = { [weak self] scene in
            guard let self, self.isActive, self.hasStarted else { return }
            self.weather.refresh(RefreshPlan.additional(for: scene))
        }
    }

    isolated deinit {
        locationTask?.cancel()
        refreshMonitor?.cancel()
        #if DEBUG
        captureTour?.cancel()
        #endif
    }

    var snapshot: WeatherSnapshot? { weather.snapshot }
    var savedLocations: [SavedLocation] { places.locations }
    var selectedLocation: SavedLocation { weather.location ?? .currentPlaceholder }
    var currentScene: BroadcastScene { navigator.scene }
    var visibleScenes: [BroadcastScene] { navigator.visibleScenes }
    var controlsVisible: Bool { navigator.controlsVisible }
    var isPaused: Bool { navigator.isPaused }
    var isRefreshing: Bool { weather.isRefreshing || locationTask != nil }
    var locationFailed: Bool { locationFailure != nil }
    var locationDeniedWithoutFallback: Bool {
        locationFailure == .authorizationDenied && weather.location == nil
    }

    var dataState: WeatherDataState {
        if snapshot != nil { return .live }
        if !hasStarted { return .waiting }
        if weather.location == nil {
            return settings.useCurrentLocation && !locationFailed ? .locating : .unavailable
        }
        return weather.failures.contains(.forecast) && !weather.isRefreshing(.forecast) ? .unavailable : .loading
    }

    var localTimeZone: TimeZone {
        TimeZone(identifier: snapshot?.timezoneIdentifier ?? selectedLocation.timezoneIdentifier) ?? .current
    }

    var dataAttributions: [DataAttribution] {
        DataAttribution.unique((snapshot?.sourceAttributions ?? []) + weather.dataAttributions
                               + search.dataAttributions + [.cma, .naturalEarth, .lunar])
    }

    func start() {
        guard !hasStarted else { return }
        hasStarted = true
        if isActive { activate() }
    }

    func setActive(_ active: Bool) {
        guard active != isActive else { return }
        isActive = active
        guard hasStarted else { return }
        if active {
            activate()
        } else {
            navigator.setActive(false)
            applyScreenAwakeSetting()
            cancelLocation()
            weather.cancelRequests()
            search.reset()
            refreshMonitor?.cancel()
            refreshMonitor = nil
            #if DEBUG
            captureTour?.cancel()
            #endif
        }
    }

    private func activate() {
        applyScreenAwakeSetting()
        // Permission can change in tvOS Settings while the app is suspended.
        // Discard the old fix before any provider can reuse it.
        if settings.useCurrentLocation, !locationFailed, weather.location != nil,
           !locationService.canReuseCurrentLocation {
            weather.select(nil)
        }
        weather.prepareForForeground()
        navigator.setActive(snapshot != nil)
        if settings.useCurrentLocation && (locationFailed || weather.location == nil) {
            requestCurrentLocation()
        } else {
            refresh()
        }
        refreshMonitor?.cancel()
        refreshMonitor = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
                guard !Task.isCancelled, let self, self.isActive else { return }
                if self.weather.location != nil { self.refresh() }
            }
        }
        #if DEBUG
        startCaptureTourIfRequested()
        #endif
    }

    func refresh(force: Bool = false) {
        guard isActive, hasStarted else { return }
        guard weather.location != nil else {
            if settings.useCurrentLocation { requestCurrentLocation() }
            return
        }
        let plan = RefreshPlan.initial.union(RefreshPlan.additional(for: currentScene))
        weather.refresh(plan, force: force)
    }

    func select(scene: BroadcastScene) { navigator.select(scene) }
    func revealControls() { navigator.interact() }
    func noteFocusInteraction() { navigator.interact() }
    func togglePause() { navigator.togglePause() }

    func applySettings(_ newSettings: AppSettings) {
        var updated = newSettings
        updated.normalizeSceneOrder()
        let modeChanged = updated.useCurrentLocation != settings.useCurrentLocation
        settings = updated
        store.save(updated)
        applyScreenAwakeSetting()
        navigator.configure(updated)
        if modeChanged {
            switchLocation(to: updated.useCurrentLocation ? nil : places.selected)
        }
    }

    func setRotationSeconds(_ seconds: Double) {
        var updated = settings
        updated.rotationSeconds = seconds
        applySettings(updated)
    }

    func chooseLocation(_ location: SavedLocation) {
        guard let saved = places.select(location) else { return }
        settings.useCurrentLocation = false
        store.save(places)
        store.save(settings)
        switchLocation(to: saved)
        showSettings = false
    }

    func chooseCurrentLocation() {
        guard locationTask == nil else { return }
        settings.useCurrentLocation = true
        store.save(settings)
        switchLocation(to: nil)
    }

    func removeFavorite(_ location: SavedLocation) {
        places.remove(location)
        store.save(places)
        if weather.location?.id == location.id {
            switchLocation(to: settings.useCurrentLocation ? nil : places.selected)
        }
    }

    private func switchLocation(to location: SavedLocation?) {
        cancelLocation()
        locationFailure = nil
        navigator.interact()
        if let location {
            loadWeather(for: location)
        } else {
            weather.select(nil)
            refresh()
        }
    }

    private func loadWeather(for location: SavedLocation) {
        // Re-selecting a favorite (including a saved fallback) preserves
        // its live frame, deadlines and any in-flight forecast.
        weather.selectIfNeeded(location)
        refresh(force: snapshot == nil)
    }

    private func cancelLocation() {
        locationTask?.cancel()
        locationTask = nil
    }

    private func requestCurrentLocation() {
        guard locationTask == nil else { return }
        if weather.location == nil { locationFailure = nil }
        locationTask = Task { [weak self, locationService] in
            guard !Task.isCancelled else { return }
            let result: Result<SavedLocation, LocationServiceError>
            do { result = .success(try await locationService.currentLocation()) }
            catch { result = .failure(error as? LocationServiceError ?? .unavailable) }
            guard !Task.isCancelled, let self, self.isActive, self.settings.useCurrentLocation else { return }
            self.locationTask = nil
            switch result {
            case .success(let candidate) where candidate.hasValidCoordinates
                && candidate.id != SavedLocation.currentPlaceholder.id && locationService.canReuseCurrentLocation:
                self.locationFailure = nil
                // Apply the same privacy boundary to injected location providers.
                self.loadWeather(for: candidate.approximateDeviceLocation)
                return
            case .success:
                self.locationFailure = .unavailable
            case .failure(let reason):
                self.locationFailure = reason
            }
            // A saved city still has a working forecast and refresh command.
            // With no city, permission denial requires a different action than
            // a temporary failure. Foreground activation rechecks both cases.
            if let saved = self.places.selected { self.loadWeather(for: saved) }
            else { self.weather.select(nil) }
        }
    }

    private func applyScreenAwakeSetting() {
        #if os(tvOS)
        UIApplication.shared.isIdleTimerDisabled = isActive && settings.keepScreenAwake
        #endif
    }

    #if DEBUG
    private func startCaptureTourIfRequested() {
        guard CommandLine.arguments.contains("--rayn-capture-tour") else { return }
        captureTour?.cancel()
        captureTour = Task { [weak self] in
            for _ in 0..<80 where self?.snapshot == nil {
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            }
            guard self?.snapshot != nil else { return }
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            for scene in BroadcastScene.allCases {
                guard !Task.isCancelled else { return }
                self?.select(scene: scene)
                let seconds = scene == .radar ? 8 : (scene == .astronomy ? 5 : 4)
                do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            }
        }
    }
    #endif
}
