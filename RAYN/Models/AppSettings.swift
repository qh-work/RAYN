import Foundation

enum BroadcastScene: String, CaseIterable, Codable, Identifiable {
    case current
    case hourly
    case daily
    case radar
    case airQuality
    case astronomy

    var id: String { rawValue }

    var title: String {
        switch self {
        case .current: return String(localized: "Now")
        case .hourly: return String(localized: "24 Hours")
        case .daily: return String(localized: "10-Day Forecast")
        case .radar: return String(localized: "Precipitation Radar")
        case .airQuality: return String(localized: "Air Quality")
        case .astronomy: return String(localized: "Astronomy")
        }
    }

    var symbolName: String {
        switch self {
        case .current: return "sun.max.fill"
        case .hourly: return "chart.xyaxis.line"
        case .daily: return "calendar"
        case .radar: return "dot.radiowaves.left.and.right"
        case .airQuality: return "aqi.medium"
        case .astronomy: return "sun.horizon"
        }
    }
}

enum TemperatureUnit: String, Codable, CaseIterable {
    case celsius
    case fahrenheit

    var title: String {
        self == .celsius ? String(localized: "Celsius (°C)") : String(localized: "Fahrenheit (°F)")
    }
}

enum MeasurementSystem: String, Codable, CaseIterable {
    case metric
    case imperial

    var title: String { self == .metric ? String(localized: "Metric") : String(localized: "Imperial") }
}

enum ClockFormat: String, Codable, CaseIterable {
    case twentyFourHour
    case twelveHour

    var title: String {
        self == .twentyFourHour ? String(localized: "24-Hour") : String(localized: "12-Hour")
    }
}

enum DynamicIntensity: String, Codable, CaseIterable {
    case low
    case medium
    case high

    var title: String {
        switch self {
        case .low: return String(localized: "Low")
        case .medium: return String(localized: "Medium")
        case .high: return String(localized: "High")
        }
    }

    var particleCount: Int {
        switch self {
        case .low: return 18
        case .medium: return 34
        case .high: return 52
        }
    }
}

enum ViewingDistance: String, Codable, CaseIterable {
    case near
    case standard
    case far

    var title: String {
        switch self {
        case .near: return String(localized: "Near")
        case .standard: return String(localized: "Standard")
        case .far: return String(localized: "Far")
        }
    }

    var scale: Double {
        switch self {
        case .near: return 0.94
        case .standard: return 1.0
        case .far: return 1.12
        }
    }
}

struct AppSettings: Codable, Equatable {
    // A device fix requires an explicit choice, including after an upgrade.
    var useCurrentLocation = false
    var temperatureUnit: TemperatureUnit = .celsius
    var measurementSystem: MeasurementSystem = .metric
    var clockFormat: ClockFormat = .twentyFourHour
    // Manual navigation is the television-friendly default. Automatic scene
    // rotation remains available as an explicit opt-in in Settings.
    var automaticRotation = false
    var rotationSeconds = 15.0
    var hiddenScenes: Set<BroadcastScene> = []
    /// User-defined navigation order. New scenes are appended automatically
    /// so settings saved by an older release remain forward-compatible.
    var sceneOrder: [BroadcastScene] = BroadcastScene.allCases
    var dynamicIntensity: DynamicIntensity = .medium
    var viewingDistance: ViewingDistance = .standard
    var lightningEnabled = true
    var nightDimMode = false
    var keepScreenAwake = false
    var reduceMotion = false

    init() {}

    var orderedScenes: [BroadcastScene] {
        Self.sanitizedSceneOrder(sceneOrder)
    }

    // Air quality is a detail opened from the home screen. It remains in
    // the persisted order for compatibility but never occupies a tab.
    var primaryScenes: [BroadcastScene] { orderedScenes.filter { $0 != .airQuality } }

    var visibleScenes: [BroadcastScene] {
        let visible = primaryScenes.filter { !hiddenScenes.contains($0) }
        return visible.isEmpty ? [.current] : visible
    }

    mutating func normalizeSceneOrder() {
        sceneOrder = orderedScenes
        if primaryScenes.allSatisfy(hiddenScenes.contains) { hiddenScenes.remove(.current) }
        rotationSeconds = rotationSeconds.isFinite ? min(30, max(8, rotationSeconds)) : 15
    }

    mutating func moveScene(_ scene: BroadcastScene, by offset: Int) {
        var order = primaryScenes
        guard let index = order.firstIndex(of: scene), order.indices.contains(index + offset) else { return }
        order.swapAt(index, index + offset)
        sceneOrder = order + [.airQuality]
    }

    static func sanitizedSceneOrder(_ proposedOrder: [BroadcastScene]) -> [BroadcastScene] {
        var seen = Set<BroadcastScene>()
        let validOrder = proposedOrder.filter { seen.insert($0).inserted }
        return validOrder + BroadcastScene.allCases.filter { !seen.contains($0) }
    }

    private enum CodingKeys: String, CodingKey {
        case useCurrentLocation
        case temperatureUnit
        case measurementSystem
        case clockFormat
        case automaticRotation
        case rotationSeconds
        case hiddenScenes
        case sceneOrder
        case dynamicIntensity
        case viewingDistance
        case lightningEnabled
        case nightDimMode
        case keepScreenAwake
        case reduceMotion
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Restore each valid preference independently. A missing or damaged
        // location flag falls back to opt-out, even if another field changed.
        func restored<T: Decodable>(_ key: CodingKeys, or fallback: T) -> T {
            (try? container.decode(T.self, forKey: key)) ?? fallback
        }
        useCurrentLocation = restored(.useCurrentLocation, or: false)
        temperatureUnit = restored(.temperatureUnit, or: .celsius)
        measurementSystem = restored(.measurementSystem, or: .metric)
        clockFormat = restored(.clockFormat, or: .twentyFourHour)
        automaticRotation = restored(.automaticRotation, or: false)
        rotationSeconds = restored(.rotationSeconds, or: 15)
        let hidden = restored(.hiddenScenes, or: [String]())
        let order = restored(.sceneOrder, or: [String]())
        hiddenScenes = Set(hidden.compactMap(BroadcastScene.init(rawValue:)))
        sceneOrder = order.compactMap(BroadcastScene.init(rawValue:))
        dynamicIntensity = restored(.dynamicIntensity, or: .medium)
        viewingDistance = restored(.viewingDistance, or: .standard)
        lightningEnabled = restored(.lightningEnabled, or: true)
        nightDimMode = restored(.nightDimMode, or: false)
        keepScreenAwake = restored(.keepScreenAwake, or: false)
        reduceMotion = restored(.reduceMotion, or: false)
        normalizeSceneOrder()
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(useCurrentLocation, forKey: .useCurrentLocation)
        try container.encode(temperatureUnit, forKey: .temperatureUnit)
        try container.encode(measurementSystem, forKey: .measurementSystem)
        try container.encode(clockFormat, forKey: .clockFormat)
        try container.encode(automaticRotation, forKey: .automaticRotation)
        try container.encode(rotationSeconds, forKey: .rotationSeconds)
        try container.encode(hiddenScenes, forKey: .hiddenScenes)
        try container.encode(orderedScenes, forKey: .sceneOrder)
        try container.encode(dynamicIntensity, forKey: .dynamicIntensity)
        try container.encode(viewingDistance, forKey: .viewingDistance)
        try container.encode(lightningEnabled, forKey: .lightningEnabled)
        try container.encode(nightDimMode, forKey: .nightDimMode)
        try container.encode(keepScreenAwake, forKey: .keepScreenAwake)
        try container.encode(reduceMotion, forKey: .reduceMotion)
    }
}

struct SavedLocation: Codable, Identifiable, Equatable, Hashable {
    var id: UUID
    var name: String
    var administrativeArea: String
    var country: String
    // Older favorites contain only the translated country name.
    var countryCode: String?
    var administrativeCode: String?
    var latitude: Double
    var longitude: Double
    var timezoneIdentifier: String
    var isFavorite: Bool

    init(
        id: UUID = UUID(),
        name: String,
        administrativeArea: String,
        country: String,
        countryCode: String? = nil,
        latitude: Double,
        longitude: Double,
        timezoneIdentifier: String,
        isFavorite: Bool = true,
        administrativeCode: String? = nil
    ) {
        self.id = id
        self.name = name
        self.administrativeArea = administrativeArea
        self.country = country
        self.countryCode = Self.normalizedCountryCode(countryCode)
        self.administrativeCode = administrativeCode
        self.latitude = latitude
        self.longitude = longitude
        self.timezoneIdentifier = timezoneIdentifier
        self.isFavorite = isFavorite
    }

    var subtitle: String {
        [administrativeArea, country].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var hasValidCoordinates: Bool {
        (-90...90).contains(latitude) && (-180...180).contains(longitude)
    }

    static func normalizedCountryCode(_ value: String?) -> String? {
        guard let code = value?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
              code.utf8.count == 2, Locale.Region.isoRegions.contains(Locale.Region(code)) else { return nil }
        return code
    }

    func matchesSelection(_ other: SavedLocation) -> Bool {
        id == other.id && hasSameCoordinates(as: other)
    }

    func hasSameCoordinates(as other: SavedLocation) -> Bool {
        latitude == other.latitude && longitude == other.longitude
    }

    static let currentID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!

    static let currentPlaceholder = SavedLocation(
        id: UUID(uuidString: "00000000-0000-0000-0000-000000000002") ?? UUID(),
        name: String(localized: "Locating…"),
        administrativeArea: "",
        country: "",
        latitude: 0,
        longitude: 0,
        timezoneIdentifier: TimeZone.current.identifier,
        isFavorite: false
    )
}
