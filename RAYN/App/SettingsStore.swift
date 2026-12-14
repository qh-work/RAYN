import Foundation

/// Persists preferences and manually saved places only. Current coordinates,
/// search results and weather never enter UserDefaults.
@MainActor
struct SettingsStore {
    private enum Key {
        static let settings = "RAYN.settings"
        static let locations = "RAYN.savedLocations"
        static let selection = "RAYN.selectedLocationID"
        static let locationMigration = "RAYN.locationPriorityMigration"
        static let rotationMigration = "RAYN.automaticRotationOptInMigration"
    }

    private let defaults: UserDefaults?

    // nil is used for isolated tests and public-city capture sessions.
    init(defaults: UserDefaults? = .standard) {
        self.defaults = defaults
    }

    func loadSettings() -> AppSettings {
        guard let defaults else { return AppConfiguration.defaultSettings }
        // Retire the old migrations without rewriting the user's choices.
        // Keep the markers so older builds cannot rerun those migrations.
        for key in [Key.locationMigration, Key.rotationMigration] where !defaults.bool(forKey: key) {
            defaults.set(true, forKey: key)
        }
        return decode(AppSettings.self, forKey: Key.settings) ?? AppConfiguration.defaultSettings
    }

    func loadPlaces() -> SavedPlaces {
        let locations = decode([SavedLocation].self, forKey: Key.locations) ?? AppConfiguration.defaultFavorites
        let selection = defaults?.string(forKey: Key.selection).flatMap(UUID.init(uuidString:))
        return SavedPlaces(locations: locations, selection: selection)
    }

    func save(_ settings: AppSettings) {
        guard let defaults, let data = try? JSONEncoder().encode(settings) else { return }
        defaults.set(data, forKey: Key.settings)
    }

    func save(_ places: SavedPlaces) {
        guard let defaults, let data = try? JSONEncoder().encode(places.locations) else { return }
        defaults.set(data, forKey: Key.locations)
        defaults.set(places.selected?.id.uuidString, forKey: Key.selection)
    }

    private func decode<T: Decodable>(_ type: T.Type, forKey key: String) -> T? {
        guard let data = defaults?.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}

/// Manual selection is independent of list order. A second search for the
/// same coordinates must not add a new UUID to a user's list.
struct SavedPlaces {
    private(set) var locations: [SavedLocation] = []
    private var selection: UUID?

    var selected: SavedLocation? {
        locations.first { $0.id == selection } ?? locations.first
    }

    init(locations: [SavedLocation] = [], selection: UUID? = nil) {
        for place in locations {
            guard let saved = add(place) else { continue }
            if selection == place.id { self.selection = saved.id }
        }
    }

    @discardableResult
    mutating func select(_ location: SavedLocation) -> SavedLocation? {
        guard let saved = add(location) else { return nil }
        selection = saved.id
        return saved
    }

    mutating func remove(_ location: SavedLocation) {
        locations.removeAll { $0.id == location.id }
        if selection == location.id { selection = nil }
    }

    private mutating func add(_ location: SavedLocation) -> SavedLocation? {
        guard location.id != SavedLocation.currentPlaceholder.id, location.id != SavedLocation.currentID,
              location.hasValidCoordinates, !location.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        if let index = locations.firstIndex(where: { $0.id == location.id || $0.hasSameCoordinates(as: location) }) {
            // A fresh search can supply the ISO code missing from a legacy
            // favorite. Keep its ID, position and localized display name.
            if locations[index].hasSameCoordinates(as: location),
               let code = SavedLocation.normalizedCountryCode(location.countryCode) {
                locations[index].countryCode = code
                if let administrativeCode = location.administrativeCode {
                    locations[index].administrativeCode = administrativeCode
                }
            }
            return locations[index]
        }
        var saved = location
        saved.isFavorite = true
        locations.append(saved)
        return saved
    }
}
