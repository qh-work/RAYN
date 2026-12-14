import SwiftUI

struct LocationPickerView: View {
    let openSettings: () -> Void
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focus: Entry?

    private enum Entry: Hashable {
        case search, current, saved(UUID)
    }

    init(openSettings: @escaping () -> Void) {
        self.openSettings = openSettings
    }

    // The same coordinates may be restored with a new UUID. Highlight the
    // place whose forecast is on screen, including a fallback after GPS fails.
    private var selection: Entry? {
        if appState.settings.useCurrentLocation && !appState.locationFailed { return .current }
        guard let location = appState.weather.location,
              let saved = appState.savedLocations.first(where: { $0.hasSameCoordinates(as: location) })
        else { return nil }
        return .saved(saved.id)
    }

    var body: some View {
        let selected = selection
        DetailPage(title: String(localized: "Cities & Location")) {
            TimelineView(.everyMinute) { timeline in
                HStack(alignment: .top, spacing: 68) {
                    currentPlace(at: timeline.date)
                        .frame(width: 520, alignment: .leading)
                        .frame(maxHeight: .infinity, alignment: .topLeading)
                        .focusSection()
                    Rule(vertical: true)
                    choices(at: timeline.date, selected: selected)
                        .focusSection()
                }
                .padding(.vertical, 20)
            }
        }
        .defaultFocus($focus, selected ?? .search, priority: .userInitiated)
        .onChange(of: selected) { previous, current in
            if current == nil && previous == focus { focus = .search }
        }
    }

    private func choices(at date: Date, selected: Entry?) -> some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Button {
                        appState.chooseCurrentLocation()
                        dismiss()
                    } label: {
                        CityChoice(city: nil, selected: selected == .current)
                    }
                    .focused($focus, equals: .current)
                    .accessibilityIdentifier("use-current-location")
                    .accessibilityAddTraits(selected == .current ? .isSelected : [])

                    if appState.savedLocations.isEmpty && !appState.locationFailed {
                        Text("Search for and select a location in Settings.")
                            .tvType(26).foregroundStyle(.white.opacity(0.76))
                    } else if !appState.savedLocations.isEmpty {
                        Text("Saved Locations").tvType(25, .medium)
                            .foregroundStyle(.white.opacity(0.76)).padding(.top, 20)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(appState.savedLocations) { city in
                            savedCity(city, at: date, selected: selected == .saved(city.id))
                                .id(city.id)
                        }
                    }
                }
                .padding(10)
                .buttonStyle(FocusButtonStyle(inset: 0, filled: true))
            }
            .onAppear {
                // The selected row can be below the first screen of a long list.
                if case .saved(let id) = selected { reader.scrollTo(id) }
            }
        }
    }

    private func savedCity(_ city: SavedLocation, at date: Date, selected: Bool) -> some View {
        let clock = WeatherClock(timezoneIdentifier: city.timezoneIdentifier, format: appState.settings.clockFormat)
        let time = TimeZone(identifier: city.timezoneIdentifier) == nil ? nil : clock.time(date)
        return Button {
            appState.chooseLocation(city)
            dismiss()
        } label: {
            CityChoice(city: city, selected: selected, time: time)
        }
        .focused($focus, equals: .saved(city.id))
        .accessibilityIdentifier("saved-city")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func currentPlace(at date: Date) -> some View {
        VStack(alignment: .leading, spacing: 26) {
            if let city = appState.weather.location {
                Text("Current Selection").tvType(25).foregroundStyle(.white.opacity(0.75))
                    .accessibilityAddTraits(.isHeader)
                VStack(alignment: .leading, spacing: 10) {
                    Text(city.name).tvType(56, .medium).lineLimit(2).minimumScaleFactor(0.6)
                    if !city.regionLabel.isEmpty {
                        Text(city.regionLabel).tvType(26).foregroundStyle(.white.opacity(0.78))
                            .lineLimit(2).minimumScaleFactor(0.8)
                    }
                }
                .accessibilityElement(children: .combine)
            } else if appState.dataState == .locating {
                Text("Locating…").tvType(35, .medium)
            } else {
                Text("Where would you like to see the weather?")
                    .tvType(35, .medium).accessibilityAddTraits(.isHeader)
            }

            if let snapshot = appState.snapshot {
                let clock = appState.settings.clock(for: snapshot)
                HStack(spacing: 20) {
                    WeatherSymbol(code: snapshot.current.weatherCode, isDay: snapshot.current.isDay, size: 54, visibility: snapshot.current.visibility)
                    TemperatureText(value: snapshot.current.temperature, unit: appState.settings.temperatureUnit, fontSize: 76)
                    Spacer(minLength: 4)
                    Text(clock.time(date)).tvType(33, .medium).monospacedDigit().singleLine()
                }
                .accessibilityElement(children: .combine)
            }
            if appState.locationFailed {
                LocationFailureNotice().tvType(24)
            }
            Rule()
            Button(action: openSettings) {
                ActionLabel(title: String(localized: "Search"), symbol: "magnifyingglass")
            }
            .buttonStyle(FocusButtonStyle(radius: 33, inset: 0, filled: true))
            .focused($focus, equals: .search)
            .accessibilityIdentifier("city-search")
        }
        .padding(.top, 16)
    }
}

/// Shared by the city picker and Settings. A failed device fix does not
/// imply that the viewer has a saved city available for fallback.
struct LocationFailureNotice: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        Label(message, systemImage: "location.slash").foregroundStyle(Color.raynGold)
    }

    private var message: String {
        if appState.locationDeniedWithoutFallback { return String(localized: "Location access was not granted.") }
        if appState.weather.location == nil { return String(localized: "Search for and select a location in Settings.") }
        return String(localized: "Location was unavailable, so the saved location was used.")
    }
}

struct CityChoice: View {
    let city: SavedLocation?
    let selected: Bool
    var time: String?
    var suggestion: LocationSuggestion?

    var body: some View {
        let symbol = city == nil ? "location" : "mappin.and.ellipse"
        HStack(spacing: 22) {
            Image(systemName: selected ? "checkmark.circle.fill" : symbol)
                .tvType(28, .medium)
                .foregroundStyle(selected ? Color.raynMint : .white.opacity(0.78))
                .frame(width: 36)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(suggestion?.title ?? city?.name ?? String(localized: "Current Location"))
                    .tvType(29, .medium).singleLine(0.7)
                if let city {
                    let region = suggestion == nil ? city.regionLabel : city.subtitle
                    if !region.isEmpty {
                        Text(region).tvType(22).singleLine(0.72).foregroundStyle(.white.opacity(0.8))
                    }
                }
                if let schools = suggestion?.schools, !schools.isEmpty {
                    Label(schools.joined(separator: "  ·  "), systemImage: "graduationcap")
                        .tvType(23, .medium).foregroundStyle(Color.raynIce)
                        .lineLimit(3).minimumScaleFactor(0.78)
                        .multilineTextAlignment(.leading)
                }
            }
            Spacer(minLength: 0)
            if let time {
                Text(time).tvType(27).monospacedDigit().singleLine().layoutPriority(1)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 13)
        .frame(maxWidth: .infinity, minHeight: 78, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private extension SavedLocation {
    // A municipality can be its own administrative area. Avoid reading the
    // same city twice while keeping the region for places that share a name.
    var regionLabel: String {
        [administrativeArea, country]
            .filter { !$0.isEmpty && $0.localizedCaseInsensitiveCompare(name) != .orderedSame }
            .joined(separator: " · ")
    }
}
