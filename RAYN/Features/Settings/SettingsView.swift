import SwiftUI

private enum SettingsCategory: String, CaseIterable {
    case cities, display, rotation, about

    var title: String {
        switch self {
        case .cities: return String(localized: "Cities & Location")
        case .display: return String(localized: "Display & Motion")
        case .rotation: return String(localized: "Scene Rotation")
        case .about: return String(localized: "About & Attribution")
        }
    }

    var symbol: String {
        switch self {
        case .cities: return "location"
        case .display: return "tv"
        case .rotation: return "arrow.triangle.2.circlepath"
        case .about: return "info.circle"
        }
    }
}

private enum SettingsFocus: Hashable {
    case category(SettingsCategory), query, option(String), rotation, source(String), privacy, privacyPolicy
}

struct SettingsView: View {
    let focusSearchOnOpen: Bool
    @State private var category = SettingsCategory.cities
    @State private var showsPolicy = false
    @FocusState private var focus: SettingsFocus?
    @Environment(AppState.self) private var appState

    init(focusSearchOnOpen: Bool = false) {
        self.focusSearchOnOpen = focusSearchOnOpen
    }

    var body: some View {
        DetailPage(title: String(localized: "Settings")) {
            HStack(alignment: .top, spacing: 52) {
                sidebar.frame(width: 450).focusSection()
                Rule(vertical: true)
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        switch category {
                        case .cities: LocationSettings(focus: $focus)
                        case .display: DisplaySettings(focus: $focus)
                        case .rotation: RotationSettings(focus: $focus)
                        case .about: AboutSettings(focus: $focus) { showsPolicy = true }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                }
                .id(category)
                .focusSection()
            }
        }
        .defaultFocus($focus, focusSearchOnOpen ? .query : .category(.cities), priority: .userInitiated)
        .onChange(of: focus) { _, value in
            if case .category(let item) = value { category = item }
        }
        .fullScreenCover(isPresented: $showsPolicy, onDismiss: {
            category = .about
            focus = .privacyPolicy
        }) {
            PrivacyPolicyPage()
        }
    }

    // Moving through the sidebar previews a section. Select takes the user
    // straight to its first relevant control, even in a very wide layout.
    private func enter(_ item: SettingsCategory) {
        category = item
        switch item {
        case .cities: focus = .query
        case .display: focus = .option(appState.settings.temperatureUnit.rawValue)
        case .rotation: focus = .rotation
        case .about:
            if let first = appState.dataAttributions.first(where: { URL(string: $0.urlString)?.scheme == "https" }) {
                focus = .source(first.id)
            } else {
                focus = .privacy
            }
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(SettingsCategory.allCases, id: \.self) { item in
                let selected = category == item
                Button { enter(item) } label: {
                    HStack(spacing: 18) {
                        Image(systemName: item.symbol).frame(width: 34).accessibilityHidden(true)
                        Text(item.title).singleLine(0.68)
                        Spacer(minLength: 0)
                        DisclosureMark().opacity(selected ? 1 : 0)
                    }
                    .tvType(27, selected ? .semibold : .regular)
                    .padding(.horizontal, 22)
                    .frame(height: 80)
                    .background(RoundedRectangle(cornerRadius: 17).fill(.white.opacity(selected ? 0.12 : 0)))
                }
                .focused($focus, equals: .category(item))
                .accessibilityIdentifier("settings-" + item.rawValue)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            Spacer(minLength: 18)
            Button { appState.refresh(force: true) } label: {
                ActionLabel(title: appState.isRefreshing ? String(localized: "Updating…") : String(localized: "Refresh Now"),
                            symbol: "arrow.clockwise")
            }
            .disabled(appState.isRefreshing || appState.locationDeniedWithoutFallback
                      || (appState.weather.location == nil && !appState.settings.useCurrentLocation))
            .accessibilityIdentifier("refresh-button")
            Text(verbatim: "\(AppConfiguration.displayName)   \(AppConfiguration.marketingVersion) (\(AppConfiguration.buildNumber))")
                .tvType(21).foregroundStyle(.white.opacity(0.7)).padding(.leading, 22)
        }
        .padding(.vertical, 14)
        .buttonStyle(FocusButtonStyle(inset: 0))
    }
}

private struct LocationSettings: View {
    let focus: FocusState<SettingsFocus?>.Binding
    @Environment(AppState.self) private var appState
    @State private var query = ""
    @State private var removing: SavedLocation? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Toggle("Use Current Location", isOn: appState.preference(\.useCurrentLocation))
                .tvType(27, .medium)
                .accessibilityIdentifier("location-mode")
            if appState.locationFailed {
                LocationFailureNotice().tvType(23)
            } else {
                Text("At launch, use the current location first. When disabled, use the location selected below. A saved location is used only if positioning fails.")
                    .tvType(23).foregroundStyle(.white.opacity(0.76))
            }
            searchBar
            results
            if !appState.savedLocations.isEmpty {
                Rule()
                Text("Saved Locations").tvType(26, .medium).accessibilityAddTraits(.isHeader)
                ForEach(appState.savedLocations) { city in
                    HStack(spacing: 19) {
                        choose(city, saved: true)
                        Button { removing = city } label: {
                            Image(systemName: "trash").tvType(25).frame(width: 75, height: 75)
                        }
                        .buttonStyle(FocusButtonStyle(inset: 0))
                        .accessibilityLabel("Remove")
                        .accessibilityValue(Text(city.name))
                        .accessibilityIdentifier("remove-saved-city")
                    }
                }
            }
        }
        .alert("Remove from Saved Locations?", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }
        ), presenting: removing) { city in
            Button("Remove", role: .destructive) { appState.removeFavorite(city) }
            Button("Cancel", role: .cancel) { }
        } message: { city in Text(city.name) }
        .onDisappear { appState.search.reset() }
    }

    private var searchBar: some View {
        HStack(spacing: 22) {
            // Cancel the previous query before submission. A delayed onChange
            // after the tvOS keyboard closes would cancel the new request.
            TextField("City, district, county, region or university", text: Binding(
                get: { query },
                set: { value in
                    guard value != query else { return }
                    appState.search.reset()
                    query = value
                }
            ))
            .tvType(27)
            .focused(focus, equals: .query)
            .submitLabel(.search)
            .onSubmit { lookup() }
            .accessibilityIdentifier("city-query")

            Button(action: lookup) {
                ActionLabel(title: String(localized: "Search"), symbol: "magnifyingglass")
            }
            .buttonStyle(FocusButtonStyle(radius: 32, inset: 0, filled: true))
            .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || appState.search.state == .searching)
            .accessibilityIdentifier("search-submit")
        }
        .padding(.vertical, 12)
    }

    @ViewBuilder private var results: some View {
        switch appState.search.state {
        case .idle:
            Text("Search by name and choose a city. State, province and university names help narrow the results.")
                .tvType(23).foregroundStyle(.white.opacity(0.78))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("city-search-hint")
        case .searching: ProgressView("Searching…").accessibilityIdentifier("city-searching")
        case .failed:
            Text("City search is unavailable. Try again.").tvType(25).foregroundStyle(Color.raynGold)
                .accessibilityIdentifier("city-search-error")
        case .results(let locations):
            if locations.isEmpty {
                Text("No matching places. Try the full city name or local spelling.")
                    .tvType(25).foregroundStyle(.white.opacity(0.84))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("city-search-empty")
            } else {
                Text("Search Results").tvType(26, .medium).accessibilityAddTraits(.isHeader)
                if locations.contains(where: { !$0.schools.isEmpty }) {
                    Text("University results show weather for the listed city.")
                        .tvType(23).foregroundStyle(.white.opacity(0.78))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("city-search-university-hint")
                }
                ForEach(locations) { result in
                    choose(result.location, saved: false, suggestion: result)
                }
            }
        }
    }

    private func choose(_ city: SavedLocation, saved: Bool, suggestion: LocationSuggestion? = nil) -> some View {
        let selected = (!appState.settings.useCurrentLocation || appState.locationFailed)
            && appState.weather.location?.hasSameCoordinates(as: city) == true
        return Button { appState.chooseLocation(city) } label: {
            CityChoice(city: city, selected: selected, suggestion: suggestion)
        }
        .buttonStyle(FocusButtonStyle(inset: 0, filled: true))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(saved ? "saved-city" : "search-result")
    }

    private func lookup() {
        guard appState.search.state != .searching else { return }
        appState.search.search(query)
    }
}

private struct DisplaySettings: View {
    let focus: FocusState<SettingsFocus?>.Binding
    @Environment(AppState.self) private var appState

    var body: some View {
        options("Temperature Unit", \.temperatureUnit, TemperatureUnit.allCases, title: \.title)
        options("Clock", \.clockFormat, ClockFormat.allCases, title: \.title)
        options("Measurement System", \.measurementSystem, MeasurementSystem.allCases, title: \.title)
        options("Viewing Distance", \.viewingDistance, ViewingDistance.allCases, title: \.title)
        Rule()
        options("Motion Intensity", \.dynamicIntensity, DynamicIntensity.allCases, title: \.title)
        Group {
            Toggle("Reduce Motion", isOn: appState.preference(\.reduceMotion))
                .accessibilityIdentifier("reduce-motion")
            Toggle("Limit Lightning Flashes", isOn: Binding(
                get: { !appState.settings.lightningEnabled },
                set: { value in appState.update { $0.lightningEnabled = !value } }
            ))
            .accessibilityIdentifier("limit-lightning")
            Toggle("Low-Brightness Night Mode", isOn: appState.preference(\.nightDimMode))
                .accessibilityIdentifier("night-dimming")
            Toggle("Keep Screen Awake", isOn: appState.preference(\.keepScreenAwake))
                .accessibilityIdentifier("screen-awake")
        }
        .tvType(27, .medium)
        Text("Keep Screen Awake prevents the screen saver while RAYN is in the foreground.")
            .tvType(23).foregroundStyle(.white.opacity(0.76))
    }

    private func options<Value: Hashable & RawRepresentable>(
        _ label: String, _ key: WritableKeyPath<AppSettings, Value>, _ values: [Value], title: KeyPath<Value, String>
    ) -> some View where Value.RawValue == String {
        HStack(spacing: 14) {
            Text(L10n.string(label)).tvType(27, .medium).singleLine()
            Spacer(minLength: 8)
            ForEach(values, id: \.self) { value in
                let selected = appState.settings[keyPath: key] == value
                Button { appState.update { $0[keyPath: key] = value } } label: {
                    HStack(spacing: 8) {
                        if selected {
                            Image(systemName: "checkmark").tvType(19, .bold)
                                .frame(width: 22).accessibilityHidden(true)
                        }
                        Text(value[keyPath: title]).tvType(25, .medium).singleLine()
                    }
                    .foregroundStyle(selected ? Color.raynInk : Color.white)
                    .padding(.horizontal, selected ? 20 : 35).frame(height: 61)
                    .background(Capsule().fill(.white.opacity(selected ? 0.95 : 0.075)))
                }
                .buttonStyle(FocusButtonStyle(radius: 32, inset: -5))
                .focused(focus, equals: .option(value.rawValue))
                .accessibilityLabel(Text(L10n.string(label)))
                .accessibilityValue(Text(value[keyPath: title]))
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("option-" + value.rawValue)
            }
        }
    }
}

private struct RotationSettings: View {
    let focus: FocusState<SettingsFocus?>.Binding
    @Environment(AppState.self) private var appState

    var body: some View {
        let settings = appState.settings
        let duration = Text("\(Int(settings.rotationSeconds)) seconds")
        Toggle("Automatically Rotate Weather Scenes", isOn: appState.preference(\.automaticRotation))
            .tvType(27, .medium)
            .focused(focus, equals: .rotation)
            .accessibilityIdentifier("automatic-rotation")
        HStack(spacing: 22) {
            Text("Time per Scene").tvType(26, .medium).singleLine()
            Spacer()
            step("minus", disabled: settings.rotationSeconds <= 8,
                 label: String(localized: "Decrease scene duration"), id: "rotation-decrease") {
                appState.setRotationSeconds(settings.rotationSeconds - 1)
            }
            .accessibilityValue(duration)
            duration.monospacedDigit().tvType(27).singleLine()
                .accessibilityIdentifier("scene-duration")
            step("plus", disabled: settings.rotationSeconds >= 30,
                 label: String(localized: "Increase scene duration"), id: "rotation-increase") {
                appState.setRotationSeconds(settings.rotationSeconds + 1)
            }
            .accessibilityValue(duration)
        }
        .disabled(!settings.automaticRotation)
        Rule()
        Text("Enabled Scenes").tvType(28, .medium).accessibilityAddTraits(.isHeader)
        Text("Use the arrows to change the navigation order").tvType(23).foregroundStyle(.white.opacity(0.75))
        ForEach(Array(settings.primaryScenes.enumerated()), id: \.element) { index, scene in
            let visible = !settings.hiddenScenes.contains(scene)
            HStack(spacing: 22) {
                Button {
                    appState.update { updated in
                        if visible { updated.hiddenScenes.insert(scene) } else { updated.hiddenScenes.remove(scene) }
                    }
                } label: {
                    HStack(spacing: 22) {
                        Image(systemName: visible ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(visible ? Color.raynMint : Color.white)
                            .accessibilityHidden(true)
                        Text(scene.title).singleLine()
                        Spacer()
                    }
                    .tvType(27, .medium).padding(.horizontal, 20).frame(height: 68)
                }
                .buttonStyle(FocusButtonStyle(inset: 0, filled: true))
                .disabled(visible && settings.visibleScenes.count == 1)
                .accessibilityAddTraits(visible ? .isSelected : [])
                .accessibilityIdentifier("visible-" + scene.rawValue)
                step("chevron.up", disabled: index == 0, label: String(localized: "Earlier"),
                     id: "scene-earlier-" + scene.rawValue) {
                    appState.update { $0.moveScene(scene, by: -1) }
                }
                .accessibilityValue(Text(scene.title))
                step("chevron.down", disabled: index == settings.primaryScenes.count - 1,
                     label: String(localized: "Later"), id: "scene-later-" + scene.rawValue) {
                    appState.update { $0.moveScene(scene, by: 1) }
                }
                .accessibilityValue(Text(scene.title))
            }
        }
    }

    private func step(_ symbol: String, disabled: Bool, label: String, id: String,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).tvType(24, .semibold).frame(width: 64, height: 64)
        }
        .buttonStyle(FocusButtonStyle(radius: 32, inset: 0, filled: true))
        .disabled(disabled)
        .accessibilityLabel(Text(label))
        .accessibilityIdentifier(id)
    }
}

private struct AboutSettings: View {
    let focus: FocusState<SettingsFocus?>.Binding
    let openPolicy: () -> Void
    @Environment(AppState.self) private var appState

    var body: some View {
        Text("About & Attribution").tvType(34, .medium).accessibilityAddTraits(.isHeader)
        Text("Weather, air quality, marine conditions, and radar appear only when a provider returns real data. Demo imagery or invented values never replace missing coverage.")
            .tvType(24).foregroundStyle(.white.opacity(0.78))
        ForEach(appState.dataAttributions) { source in
            if let destination = URL(string: source.urlString), destination.scheme == "https" {
                Link(destination: destination) {
                    HStack(spacing: 22) {
                        if let url = source.logoURLString.flatMap(URL.init(string:)), url.scheme == "https" {
                            AsyncImage(url: url) { image in
                                image.resizable().scaledToFit()
                            } placeholder: { Text(source.title).singleLine() }
                            .frame(width: 152, height: 36).accessibilityHidden(true)
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            Text(source.title).tvType(27, .medium)
                            Text(source.detail).tvType(22).foregroundStyle(.white.opacity(0.78))
                        }
                        Spacer()
                        if let host = destination.host(percentEncoded: false) {
                            Text(verbatim: host).tvType(21).singleLine().foregroundStyle(Color.raynIce)
                        }
                        Image(systemName: "arrow.up.right").accessibilityHidden(true)
                    }
                    .padding(21)
                }
                .buttonStyle(FocusButtonStyle(inset: 0, filled: true))
                .focused(focus, equals: .source(source.id))
                .accessibilityIdentifier("source-" + source.id)
            }
        }
        Rule()
        Text("Privacy").tvType(30, .medium).accessibilityAddTraits(.isHeader)
        Text("Searches start on this Apple TV and may use Open-Meteo, Wikidata and ROR. Weather requests use coordinates. RAYN rounds device coordinates to two decimal places. Open-Meteo may keep request logs for up to 90 days.")
            .tvType(24).foregroundStyle(.white.opacity(0.78))
            .focusable()
            .focused(focus, equals: .privacy)
            .accessibilityIdentifier("privacy")
        Button(action: openPolicy) {
            ActionLabel(title: String(localized: "Privacy Policy"), symbol: "hand.raised")
        }
        .buttonStyle(FocusButtonStyle(radius: 30, inset: 0, filled: true))
        .focused(focus, equals: .privacyPolicy)
        .accessibilityIdentifier("privacy-policy")
    }
}

private struct PrivacyPolicyPage: View {
    @FocusState private var focused: String?

    var body: some View {
        DetailPage(title: String(localized: "Privacy Policy"), subtitle: AppConfiguration.displayName + "  ·  QHWORK") {
            ScrollView {
                VStack(spacing: 10) {
                    section("location", "Current Location",
                            "Location is off on a new install. Upgrades keep your setting. With permission, RAYN rounds both coordinates to two decimal places before asking Apple Maps for a city name or requesting weather.")
                    section("search", "Search Cities",
                            "After you submit a search, RAYN checks cities and districts in China on this Apple TV. If there is no match, Open-Meteo and Wikidata may receive your query, language and any country filter. ROR receives only public institution IDs. RAYN saves only the place you choose.")
                    section("weather", "Weather services",
                            "Open-Meteo uses coordinates for weather and air quality. Opening Astronomy also requests marine conditions. Some versions use Apple WeatherKit for forecasts.")
                    section("radar", "Alerts and radar",
                            "The US National Weather Service checks coordinates for US alerts. Opening radar sends the map area to Apple Maps and to NOAA or RainViewer.")
                    section("bulletins", "Recent official bulletins",
                            "Opening alerts for a supported location in mainland China requests a public WMO feed and selected local notices. Matching happens on this TV. These requests contain no coordinates.")
                    section("logs", "Provider logs",
                            "Providers can see your IP address. Open-Meteo may keep logs containing coordinates for up to 90 days for troubleshooting. Contact each provider to request deletion of its records.")
                    section("storage", "Saved Locations",
                            "RAYN stores only settings and saved cities on this Apple TV. In Cities & Location, remove cities or turn off Use Current Location. Deleting RAYN clears its local data.")
                    section("contact", "Contact",
                            "RAYN has no accounts, ads or tracking. Send privacy questions to QHWORK on GitHub. Issues are public. Do not post personal details.",
                            address: "github.com/qh-work/RAYN/issues")
                }
                .padding(12)
            }
            .focusSection()
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("privacy-content")
        }
    }

    private func section(_ id: String, _ title: LocalizedStringKey, _ detail: LocalizedStringKey,
                         address: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 40) {
            Text(title).tvType(29, .semibold).foregroundStyle(Color.raynIce)
                .frame(width: 370, alignment: .leading)
            VStack(alignment: .leading, spacing: 12) {
                Text(detail).tvType(27).lineSpacing(6)
                if let address { Text(verbatim: address).tvType(25, .medium).foregroundStyle(Color.raynMint) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(24)
        .background(RoundedRectangle(cornerRadius: 18).fill(.white.opacity(focused == id ? 0.12 : 0)))
        .accessibilityElement(children: .combine)
        .focusable()
        .focused($focused, equals: id)
        .accessibilityIdentifier("privacy-" + id)
    }
}

private extension AppState {
    func update(_ change: (inout AppSettings) -> Void) {
        var updated = settings
        change(&updated)
        applySettings(updated)
    }

    func preference<Value>(_ key: WritableKeyPath<AppSettings, Value>) -> Binding<Value> {
        Binding(get: { self.settings[keyPath: key] },
                set: { value in self.update { $0[keyPath: key] = value } })
    }
}
