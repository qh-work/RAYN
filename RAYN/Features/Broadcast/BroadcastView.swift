import SwiftUI
import os

private var shouldOpenLocationPickerForCapture: Bool {
    #if DEBUG
    CommandLine.arguments.contains("--rayn-location-picker")
    #else
    false
    #endif
}

struct BroadcastView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.resetFocus) private var resetFocus
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @State private var presentedScene: BroadcastScene = .current
    @State private var sceneOpacity = 1.0
    @State private var sceneTransitionTask: Task<Void, Never>?
    @State private var transitionGeneration = 0
    @State private var transitionInterval: OSSignpostIntervalState?
    @State private var initialHour: (city: SavedLocation, time: Date)?
    @State private var radarPlaybackCommand = 0
    @State private var showLocationPicker = shouldOpenLocationPickerForCapture
    @State private var openSettingsAfterLocationPicker = false
    @Namespace private var broadcastFocusScope

    private var effectiveReduceMotion: Bool { appState.settings.reduceMotion || systemReduceMotion }
    private var isAtRoot: Bool { appState.snapshot == nil || appState.currentScene == appState.navigator.home }

    var body: some View {
        @Bindable var state = appState
        GeometryReader { geometry in
            let settings = appState.settings
            let snapshot = appState.snapshot
            ZStack {
                DynamicSkyView(location: snapshot?.location, theme: snapshot?.theme ?? .clearNight,
                               cloudCover: snapshot?.current.cloudCover ?? 0, windSpeed: snapshot?.current.windSpeed ?? 0,
                               windDirection: snapshot?.current.windDirection ?? 0,
                               precipitation: snapshot?.current.precipitation ?? 0,
                               visibility: snapshot?.current.visibility ?? 100,
                               intensity: settings.dynamicIntensity, reduceMotion: effectiveReduceMotion,
                               lightningEnabled: settings.lightningEnabled, detailMode: presentedScene != .current)
                    .equatable()

                if let snapshot {
                    VStack(spacing: 0) {
                        // On the home screen the controls flank the city. Keep
                        // the entire sky available for the central reading.
                        ZStack(alignment: .top) {
                            sceneContent(scene: presentedScene, snapshot: snapshot)
                                .padding(.top, presentedScene == .current ? 0 : geometry.size.height * 0.067)
                                .padding(.bottom, presentedScene == .current ? geometry.size.height * 0.014 : 0)
                                .id(snapshot.location.id)
                                .opacity(sceneOpacity)
                                .allowsHitTesting(sceneOpacity > 0.99)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .accessibilityElement(children: .contain)
                                .accessibilityIdentifier("scene-" + presentedScene.rawValue)

                            BroadcastHeader(snapshot: snapshot, scope: broadcastFocusScope,
                                            isHome: presentedScene == .current) {
                                showLocationPicker = true
                            }
                            .frame(height: geometry.size.height * 0.067)
                        }

                        BroadcastFooter(snapshot: snapshot)
                            .frame(height: geometry.size.height * 0.041)
                    }
                    .focusScope(broadcastFocusScope)
                    .padding(.horizontal, geometry.size.width * 0.052)
                    .padding(.vertical, geometry.size.height / 18)
                } else {
                    WeatherPlaceholder {
                        openSettingsAfterLocationPicker = true
                        appState.showSettings = true
                    }
                }

                if settings.nightDimMode, let snapshot {
                    Color.black
                        .opacity(RAYNNightDimming.opacity(isDay: snapshot.current.isDay, enabled: true))
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .foregroundStyle(.white)
            .environment(\.raynLayoutScale, RAYNLayout.scale(for: geometry.size, viewingDistance: settings.viewingDistance))
        }
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
        // The focus engine owns directional movement. A swipe must not
        // activate a tab and advance a page in the same event.
        .onMoveCommand { _ in appState.noteFocusInteraction() }
        .onPlayPauseCommand {
            if presentedScene == .radar {
                radarPlaybackCommand &+= 1
                appState.noteFocusInteraction()
            } else if appState.settings.automaticRotation {
                appState.togglePause()
            }
        }
        .onExitCommand(perform: isAtRoot ? nil : { goHome() })
        .task {
            presentedScene = appState.currentScene
            sceneOpacity = 1
            appState.start()
        }
        .task(id: appState.snapshot?.location.id) {
            guard appState.snapshot != nil else { return }
            await Task.yield()
            if !Task.isCancelled { resetFocus(in: broadcastFocusScope) }
        }
        .onChange(of: appState.currentScene) { _, nextScene in present(nextScene) }
        .onChange(of: appState.weather.location) { _, place in
            if let initialHour, place?.matchesSelection(initialHour.city) != true { self.initialHour = nil }
        }
        .onChange(of: showLocationPicker, initial: true) { _, visible in
            appState.navigator.setOverlay(.cities, presented: visible)
        }
        .onDisappear {
            transitionGeneration &+= 1
            sceneTransitionTask?.cancel()
            sceneOpacity = 1
            finishTransitionMeasurement()
        }
        .fullScreenCover(isPresented: $state.showSettings, onDismiss: {
            openSettingsAfterLocationPicker = false
        }) {
            SettingsView(focusSearchOnOpen: openSettingsAfterLocationPicker)
        }
        .fullScreenCover(isPresented: $showLocationPicker, onDismiss: {
            if openSettingsAfterLocationPicker {
                appState.showSettings = true
            }
        }) {
            LocationPickerView {
                openSettingsAfterLocationPicker = true
                showLocationPicker = false
            }
        }
    }

    private func goHome() { appState.select(scene: appState.navigator.home) }

    @ViewBuilder
    private func sceneContent(scene: BroadcastScene, snapshot: WeatherSnapshot) -> some View {
        switch scene {
        case .current:
            CurrentWeatherScene(snapshot: snapshot) { time in
                initialHour = time.map { (snapshot.location, $0) }
                appState.select(scene: .hourly)
            }
        case .hourly:
            // A different city can have a sample at exactly the same UTC
            // instant. Only the originating place should inherit that choice.
            let time = initialHour.flatMap { $0.city.matchesSelection(snapshot.location) ? $0.time : nil }
            HourlyForecastScene(snapshot: snapshot, initialHour: time)
        case .daily:
            DailyForecastScene(snapshot: snapshot)
        case .radar:
            RadarScene(snapshot: snapshot, playbackCommand: radarPlaybackCommand)
        case .airQuality:
            AirQualityScene(snapshot: snapshot)
        case .astronomy:
            AstronomyScene(snapshot: snapshot)
        }
    }

    private func present(_ nextScene: BroadcastScene) {
        sceneTransitionTask?.cancel()
        transitionGeneration += 1
        let generation = transitionGeneration
        finishTransitionMeasurement()
        if nextScene != .hourly { initialHour = nil }

        guard nextScene != presentedScene else {
            if effectiveReduceMotion {
                sceneOpacity = 1
            } else {
                withAnimation(.easeOut(duration: ScenePerformancePolicy.fadeInDuration)) {
                    sceneOpacity = 1
                }
            }
            return
        }

        if effectiveReduceMotion {
            // Honor the system's Reduce Motion setting: switch content in a
            // single non-animated transaction instead of fading and delaying.
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                presentedScene = nextScene
                sceneOpacity = 1
            }
            return
        }

        transitionInterval = RAYNPerformance.beginSceneTransition(from: presentedScene, to: nextScene)
        withAnimation(.easeOut(duration: ScenePerformancePolicy.fadeOutDuration), completionCriteria: .logicallyComplete) {
            sceneOpacity = 0
        } completion: {
            guard generation == transitionGeneration else { return }
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                presentedScene = nextScene
            }
            sceneTransitionTask = Task { @MainActor in
                // Allow SwiftUI to schedule the replacement. No timed guess
                // decides when the preceding animation has completed.
                await Task.yield()
                guard !Task.isCancelled, generation == transitionGeneration else { return }
                withAnimation(.easeOut(duration: ScenePerformancePolicy.fadeInDuration), completionCriteria: .logicallyComplete) {
                    sceneOpacity = 1
                } completion: {
                    guard generation == transitionGeneration else { return }
                    finishTransitionMeasurement()
                }
            }
        }
    }

    private func finishTransitionMeasurement() {
        if let interval = transitionInterval {
            RAYNPerformance.endSceneTransition(interval)
            transitionInterval = nil
        }
    }
}

private struct BroadcastLocationButton: View {
    let name: String
    let sidebar: Bool
    let openCities: () -> Void

    var body: some View {
        Button(action: openCities) {
            if sidebar {
                Image(systemName: "sidebar.left")
                    .tvType(29, .medium)
                    .frame(width: 54, height: 54)
            } else {
                HStack(spacing: 10) {
                    Text(name).tvType(31, .semibold).singleLine(0.67)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 17, weight: .medium))
                        .frame(width: 18)
                        .foregroundStyle(.white.opacity(0.82))
                        .accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(FocusButtonStyle(radius: sidebar ? 27 : 18, inset: sidebar ? 0 : -8))
        .accessibilityLabel("Cities & Location")
        .accessibilityValue(Text(name))
        .accessibilityIdentifier("location-switcher")
    }
}

private struct BroadcastHeader: View {
    let snapshot: WeatherSnapshot
    let scope: Namespace.ID
    let isHome: Bool
    let openCities: () -> Void
    @Environment(AppState.self) private var appState
    @FocusState private var focused: BroadcastScene?
    @State private var showAlerts = false

    var body: some View {
        Group {
            if isHome {
                homeBar
            } else {
                navigationBar
            }
        }
        .focusSection()
        .opacity(appState.controlsVisible ? 1 : 0.84)
        .fullScreenCover(isPresented: $showAlerts) {
            OfficialAlertsView().pausesRotation(.alerts)
        }
        .onChange(of: focused) { _, value in
            if value != nil { appState.noteFocusInteraction() }
        }
    }

    private var homeBar: some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                HStack(spacing: 14) {
                    BroadcastLocationButton(name: snapshot.location.name, sidebar: true, openCities: openCities)
                        .prefersDefaultFocus(true, in: scope)
                    TimelineView(.everyMinute) { timeline in
                        Text(appState.settings.clock(for: snapshot).dateLabel(timeline.date))
                            .tvType(23, .medium).singleLine()
                    }
                }
                .frame(width: geometry.size.width * 0.27, alignment: .leading)

                Spacer(minLength: 0)

                HStack(spacing: 10) {
                    clock.padding(.trailing, 9)
                    if appState.visibleScenes.contains(.radar) {
                        shortcut(.radar, symbol: "dot.radiowaves.left.and.right")
                    }
                    if appState.visibleScenes.contains(.astronomy) {
                        shortcut(.astronomy, symbol: "sun.horizon")
                    }
                    settingsButton
                }
                .frame(width: geometry.size.width * 0.27, alignment: .trailing)
                .overlay(alignment: .bottomTrailing) {
                    if let focused, appState.controlsVisible {
                        Text(focused.title).tvType(21, .medium).singleLine()
                            .padding(.trailing, 10)
                            .offset(y: 34)
                            .accessibilityHidden(true)
                    }
                }
            }
            .frame(maxHeight: .infinity)
        }
        .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
    }

    private var clock: some View {
        TimelineView(.everyMinute) { time in
            Text(appState.settings.clock(for: snapshot).time(time.date))
                .tvType(isHome ? 27 : 32, .medium).monospacedDigit().singleLine()
                .accessibilityIdentifier("local-clock")
        }
    }

    private var settingsButton: some View {
        Button { appState.showSettings = true } label: {
            Image(systemName: "gearshape")
                .tvType(isHome ? 27 : 31, .medium)
                .frame(width: 52, height: 52)
        }
        .buttonStyle(FocusButtonStyle(radius: 26, inset: 0))
        .accessibilityLabel("Settings")
        .accessibilityIdentifier("settings-button")
    }

    private func shortcut(_ scene: BroadcastScene, symbol: String) -> some View {
        Button {
            appState.select(scene: scene)
        } label: {
            Image(systemName: symbol)
                .tvType(27, .medium)
                .frame(width: 52, height: 52)
        }
        .buttonStyle(FocusButtonStyle(radius: 26, inset: 0))
        .focused($focused, equals: scene)
        .accessibilityLabel(Text(scene.title))
        .accessibilityIdentifier("nav-" + scene.rawValue)
    }

    private var navigationBar: some View {
        HStack(spacing: 20) {
            BroadcastLocationButton(name: snapshot.location.name, sidebar: false, openCities: openCities)
                .frame(width: 220, alignment: .leading)

            HStack(spacing: 12) {
                ForEach(appState.visibleScenes) { scene in
                    let selected = scene == appState.currentScene
                    Button {
                        appState.select(scene: scene)
                    } label: {
                        Text(scene.title)
                            .tvType(27, selected ? .semibold : .medium)
                            .singleLine(0.68)
                            .padding(.horizontal, 23)
                            .frame(height: 61)
                            .foregroundStyle(selected ? Color.raynInk : .white.opacity(focused == scene ? 1 : 0.78))
                            .background(Capsule().fill(.white.opacity(selected ? 0.96 : 0)))
                    }
                    .buttonStyle(FocusButtonStyle(radius: 34, inset: -5))
                    .focused($focused, equals: scene)
                    .prefersDefaultFocus((selected && scene != .daily) || (appState.currentScene == .airQuality && scene == appState.navigator.home), in: scope)
                    .accessibilityIdentifier("nav-" + scene.rawValue)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
                // Hiding the current-conditions tab must not hide its detail destinations.
                if !appState.visibleScenes.contains(.current) {
                    Button { appState.select(scene: .airQuality) } label: {
                        Image(systemName: "aqi.medium").font(.system(size: 28)).frame(width: 56, height: 52)
                    }
                    .buttonStyle(FocusButtonStyle(radius: 30, inset: -3))
                    .accessibilityLabel("Air Quality")
                    .accessibilityIdentifier("air-summary")
                    Button { showAlerts = true } label: {
                        TimelineView(.everyMinute) { time in
                            let active = !snapshot.activeAlerts(at: time.date).isEmpty
                            Image(systemName: active ? "exclamationmark.triangle.fill" : "exclamationmark.shield")
                                .font(.system(size: 28))
                                .foregroundStyle(active ? Color.raynGold : .white)
                                .frame(width: 56, height: 52)
                        }
                    }
                    .buttonStyle(FocusButtonStyle(radius: 30, inset: -3))
                    .accessibilityLabel("Official Alerts")
                    .accessibilityIdentifier("official-alerts")
                }
            }
            .frame(maxWidth: .infinity)

            HStack(spacing: 22) {
                clock
                settingsButton
            }
            .frame(width: 220, alignment: .trailing)
        }
    }
}

private struct BroadcastFooter: View {
    let snapshot: WeatherSnapshot
    @Environment(AppState.self) private var appState

    @ViewBuilder private var status: some View {
        #if DEBUG
        if UITestWeather.isEnabled {
            Text(verbatim: "UI TEST").accessibilityIdentifier("ui-test-weather")
        } else {
            liveStatus
        }
        #else
        liveStatus
        #endif
    }

    @ViewBuilder private var liveStatus: some View {
        Circle().fill(Color.raynMint).frame(width: 10, height: 10)
        Text("Live")
    }

    private func sourceLabel(showingAir: Bool) -> String {
        #if DEBUG
        if UITestWeather.isEnabled { return AppConfiguration.displayName }
        #endif
        if showingAir || (appState.currentScene == .current && snapshot.airQuality != nil && snapshot.source == "Open-Meteo") {
            return "CAMS ENSEMBLE  ·  Open-Meteo.com  ·  CC BY 4.0"
        }
        return snapshot.source == "Open-Meteo" ? "Open-Meteo.com  ·  CC BY 4.0" : snapshot.source
    }

    var body: some View {
        let air = appState.currentScene == .airQuality ? snapshot.airQuality : nil
        HStack(spacing: 25) {
            HStack(spacing: 11) {
                if appState.locationFailed {
                    Image(systemName: "location.slash")
                    Text("Location was unavailable, so the saved location was used.")
                } else {
                    status
                }
            }
            .foregroundStyle(.white.opacity(0.92))
            DataFreshnessLabel(updatedAt: air?.updatedAt ?? snapshot.updatedAt, fetchedAt: air == nil ? snapshot.fetchedAt : air?.fetchedAt,
                               clock: appState.settings.clock(for: snapshot))
            if appState.isPaused && appState.settings.automaticRotation {
                Label("Paused", systemImage: "pause.fill").foregroundStyle(Color.raynGold)
                    .accessibilityIdentifier("rotation-paused")
            }
            Spacer(minLength: 18)
            Text(verbatim: sourceLabel(showingAir: air != nil))
            Rule(vertical: true).frame(height: 23)
            Text(verbatim: appState.settings.temperatureUnit == .celsius ? "°C" : "°F")
        }
        .tvType(appState.currentScene == .current ? 20 : 23)
        .singleLine()
        .foregroundStyle(.white.opacity(0.82))
    }
}

private struct WeatherPlaceholder: View {
    let openSearch: () -> Void
    @Environment(AppState.self) private var appState
    @FocusState private var searchFocused: Bool
    private var needsCity: Bool { !appState.settings.useCurrentLocation && appState.weather.location == nil }
    private var unavailable: Bool { appState.dataState == .unavailable }

    var body: some View {
        VStack(spacing: 26) {
            RAYNWordmark().padding(.bottom, 29)
            if needsCity {
                Text("Where would you like to see the weather?")
                    .tvType(54, .medium).accessibilityAddTraits(.isHeader)
                Text("Search for a city, or let RAYN use this Apple TV’s approximate location.")
                    .tvType(29).foregroundStyle(.white.opacity(0.8))
            } else {
                if appState.locationDeniedWithoutFallback {
                    Text("Location access was not granted.")
                        .tvType(44, .medium).accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("location-denied")
                } else {
                    if !unavailable { ProgressView().controlSize(.large) }
                    Text(unavailable ? String(localized: "Live weather is temporarily unavailable") : String(localized: "Loading live weather"))
                        .tvType(44, .medium)
                }
                Text(detail).tvType(27).foregroundStyle(.white.opacity(0.78))
            }
            HStack(spacing: 28) {
                if needsCity || unavailable {
                    Button(action: openSearch) {
                        ActionLabel(title: String(localized: "Search Cities"), symbol: "magnifyingglass")
                    }
                    .focused($searchFocused)
                    .accessibilityIdentifier("welcome-search")
                }
                if needsCity {
                    Button { appState.chooseCurrentLocation() } label: {
                        ActionLabel(title: String(localized: "Use Current Location"), symbol: "location")
                    }
                    .accessibilityIdentifier("welcome-location")
                } else if unavailable && !appState.locationDeniedWithoutFallback {
                    Button { appState.refresh(force: true) } label: {
                        ActionLabel(title: String(localized: "Try Again"), symbol: "arrow.clockwise")
                    }
                    .accessibilityIdentifier("weather-retry")
                }
                Button { appState.showSettings = true } label: {
                    ActionLabel(title: String(localized: "Settings"), symbol: "gearshape")
                }
                .accessibilityIdentifier("settings-button")
            }
            .padding(.top, 22)
            .buttonStyle(FocusButtonStyle(radius: 32, inset: 0, filled: true))
        }
        .frame(maxWidth: 1440)
        .multilineTextAlignment(.center)
        .defaultFocus($searchFocused, true)
        .onChange(of: appState.locationDeniedWithoutFallback) { _, denied in
            if denied && !appState.showSettings { searchFocused = true }
        }
    }

    private var detail: String {
        switch appState.dataState {
        case .locating: return String(localized: "Reading the Apple TV's current location")
        case .loading: return String(localized: "Loading live weather for \(appState.selectedLocation.name)")
        case .unavailable:
            return appState.weather.location == nil
                ? String(localized: "Search for and select a location in Settings.")
                : String(localized: "Check the Apple TV's network connection.")
        case .waiting, .live: return String(localized: "Preparing…")
        }
    }
}
