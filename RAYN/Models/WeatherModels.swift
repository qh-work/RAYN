import Foundation

struct CurrentConditions: Codable, Equatable {
    var temperature: Double
    var feelsLike: Double
    var high: Double
    var low: Double
    var relativeHumidity: Double
    var dewPoint: Double
    var pressure: Double
    var visibility: Double
    var cloudCover: Double
    var windSpeed: Double
    var windDirection: Double
    var windGust: Double
    var uvIndex: Double?
    var precipitationProbability: Double?
    var precipitation: Double
    var weatherCode: Int
    var isDay: Bool
    var sunrise: Date?
    var sunset: Date?
    var rain: Double? = nil
    var snowfall: Double? = nil
    var cloudCoverLow: Double? = nil
    var cloudCoverMid: Double? = nil
    var cloudCoverHigh: Double? = nil
    var daylightDuration: Double? = nil
    var moonrise: Date? = nil
    var moonset: Date? = nil
}

struct HourlyForecastPoint: Codable, Identifiable, Equatable {
    var id: Date { time }
    var time: Date
    var temperature: Double
    var apparentTemperature: Double
    var precipitationProbability: Double
    var precipitation: Double
    var snowfall: Double
    var windSpeed: Double
    var windDirection: Double
    var weatherCode: Int
    var isDay: Bool
    var windGust: Double? = nil
    var visibility: Double? = nil
    var uvIndex: Double? = nil
}

struct DailyForecastPoint: Codable, Identifiable, Equatable {
    var id: Date { date }
    var date: Date
    var high: Double
    var low: Double
    var weatherCode: Int
    var precipitationProbability: Double
    var precipitation: Double
    var windSpeed: Double
    var windGust: Double
    var sunrise: Date?
    var sunset: Date?
    var uvIndex: Double? = nil
    var daylightDuration: Double? = nil
    var moonrise: Date? = nil
    var moonset: Date? = nil
    // Optional for older snapshots, partial forecast horizons and providers
    // that do not publish hourly readings for this particular day.
    var hours: [HourlyForecastPoint]? = nil
}

extension Array where Element == DailyForecastPoint {
    /// Calendar boundaries, never a fixed count of 24 samples. Keep both
    /// occurrences of 01:00 in autumn, and leave a missing hour missing.
    func withForecastHours(_ hourly: [HourlyForecastPoint], in zone: TimeZone) -> [DailyForecastPoint] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        var seen = Set<Date>()
        let unique = hourly.filter { seen.insert($0.time).inserted }
        let groups = Dictionary(grouping: unique) { calendar.startOfDay(for: $0.time) }
        return map { point in
            var day = point
            day.hours = groups[calendar.startOfDay(for: day.date)]?.sorted { $0.time < $1.time }
            return day
        }
    }
}

struct PollutantValue: Codable, Identifiable, Equatable {
    var id: String { key }
    var key: String
    var title: String
    var value: Double
    var unit: String
}

struct AirQualityPoint: Codable, Equatable, Identifiable {
    var id: Date { time }
    let time: Date
    let value: Double?
    var concentrations: [String: Double]? = nil
}

struct AirQualitySnapshot: Codable, Equatable {
    var europeanAQI: Double
    var pm25: Double?
    var pm10: Double?
    var ozone: Double?
    var nitrogenDioxide: Double?
    var sulphurDioxide: Double?
    var carbonMonoxide: Double?
    var updatedAt: Date
    /// Time at which the provider response was received by the app.
    var fetchedAt: Date? = nil
    var hourly: [AirQualityPoint]? = nil

    var level: String { Self.level(for: europeanAQI) }

    static func level(for value: Double) -> String {
        switch value {
        case ...20: return String(localized: "Excellent")
        case ...40: return String(localized: "Good")
        case ...60: return String(localized: "Moderate")
        case ...80: return String(localized: "Poor")
        case ...100: return String(localized: "Very Poor")
        default: return String(localized: "Extremely Poor")
        }
    }

    var advice: String { Self.advice(for: europeanAQI) }

    static func advice(for value: Double) -> String {
        switch value {
        case ...40: return String(localized: "Air quality is suitable for outdoor activities. Sensitive groups can adjust as needed.")
        case ...80: return String(localized: "Sensitive groups should reduce prolonged or intense outdoor activity.")
        default: return String(localized: "Reduce time outdoors and take precautions when necessary.")
        }
    }

    var pollutants: [PollutantValue] {
        let readings: [(String, String, Double?)] = [
            ("pm25", "PM2.5", pm25), ("pm10", "PM10", pm10), ("o3", "O₃", ozone),
            ("no2", "NO₂", nitrogenDioxide), ("so2", "SO₂", sulphurDioxide), ("co", "CO", carbonMonoxide)
        ]
        return readings.compactMap { key, title, reading in
            guard let value = reading, value.isFinite, value >= 0 else { return nil }
            return PollutantValue(key: key, title: title, value: value, unit: "μg/m³")
        }
    }

}

struct RadarFrame: Codable, Identifiable, Equatable {
    var id: Int { timestamp }
    var timestamp: Int
    var tilePath: String?
    /// Full `{z}/{x}/{y}` tile template when a provider supplies one.
    /// Keeping this optional preserves compatibility with older snapshots.
    var tileURLTemplate: String?
    var tileDescriptor: RadarTileDescriptor? = nil
    var source: String
    var isForecast: Bool

    var date: Date { Date(timeIntervalSince1970: TimeInterval(timestamp)) }

    init(
        timestamp: Int,
        tilePath: String? = nil,
        tileURLTemplate: String? = nil,
        source: String,
        isForecast: Bool = false
    ) {
        self.timestamp = timestamp
        self.tilePath = tilePath
        self.tileURLTemplate = tileURLTemplate
        self.source = source
        self.isForecast = isForecast
    }

    enum CodingKeys: String, CodingKey {
        case timestamp
        case tilePath
        case tileURLTemplate
        case tileDescriptor
        case source
        case isForecast
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        timestamp = try container.decode(Int.self, forKey: .timestamp)
        tilePath = try container.decodeIfPresent(String.self, forKey: .tilePath)
        tileURLTemplate = try container.decodeIfPresent(String.self, forKey: .tileURLTemplate)
        tileDescriptor = try container.decodeIfPresent(RadarTileDescriptor.self, forKey: .tileDescriptor)
        source = try container.decode(String.self, forKey: .source)
        isForecast = try container.decodeIfPresent(Bool.self, forKey: .isForecast) ?? false
    }
}

struct RadarSnapshot: Codable, Equatable {
    var frames: [RadarFrame]
    var selectedIndex: Int
    var isAvailable: Bool
    var message: String?

    static let unavailable = RadarSnapshot(
        frames: [], selectedIndex: 0, isAvailable: false,
        message: String(localized: "No radar imagery is available for this area.")
    )
}

struct MarineSnapshot: Codable, Equatable {
    var waveHeight: Double
    var waveDirection: Double?
    var wavePeriod: Double?
    var windWaveHeight: Double?
    var swellWaveHeight: Double?
    var updatedAt: Date
    /// Time at which the provider response was received by the app.
    var fetchedAt: Date? = nil
    var seaSurfaceTemperature: Double? = nil
    var oceanCurrentVelocity: Double? = nil
    var oceanCurrentDirection: Double? = nil
    var seaLevelHeight: Double? = nil
    var hourly: [MarineForecastPoint]? = nil
}

struct MarineForecastPoint: Codable, Identifiable, Equatable {
    var id: Date { time }
    var time: Date
    var waveHeight: Double
    var waveDirection: Double?
    var wavePeriod: Double?
    var windWaveHeight: Double?
    var swellWaveHeight: Double?
    var seaSurfaceTemperature: Double? = nil
    var oceanCurrentVelocity: Double? = nil
    var oceanCurrentDirection: Double? = nil
    var seaLevelHeight: Double? = nil
}

struct WeatherAlertItem: Codable, Identifiable, Equatable {
    var id: UUID
    var title: String
    var issuer: String
    var startDate: Date
    var endDate: Date
    var detailURL: String?
    var providerIdentifier: String? = nil
    var severity: String? = nil
    var body: String? = nil

    init(id: UUID = UUID(), title: String, issuer: String, startDate: Date, endDate: Date, detailURL: String? = nil) {
        self.id = id
        self.title = title
        self.issuer = issuer
        self.startDate = startDate
        self.endDate = endDate
        self.detailURL = detailURL
    }
}

struct WeatherSummary: Codable, Equatable {
    var headline: String
    var detail: String
    var insights: [String]
    var hasAlert: Bool

    static let empty = WeatherSummary(
        headline: String(localized: "Preparing weather summary"),
        detail: String(localized: "Weather data is loading."),
        insights: [],
        hasAlert: false
    )
}

enum ClothingIndex: String, Equatable {
    case cool
    case comfortable
    case light
    case hot

    var title: String {
        switch self {
        case .cool: return String(localized: "Cool")
        case .comfortable: return String(localized: "Comfortable")
        case .light: return String(localized: "Mild")
        case .hot: return String(localized: "Hot")
        }
    }

    var symbolName: String {
        switch self {
        case .cool: return "tshirt.fill"
        case .comfortable: return "tshirt.fill"
        case .light: return "tshirt.fill"
        case .hot: return "sun.max.fill"
        }
    }
}

struct ClothingAdvice: Equatable {
    var index: ClothingIndex
    var outfit: String
    var detail: String
}

enum ClothingAdviceBuilder {
    static func make(from current: CurrentConditions) -> ClothingAdvice {
        let apparent = current.feelsLike
        let index: ClothingIndex
        let outfit: String
        let detail: String

        switch apparent {
        case ..<8:
            index = .cool
            outfit = String(localized: "Heavy coat or down jacket")
            detail = String(localized: "It feels cold. Keep warm, especially in the morning and evening.")
        case 8..<16:
            index = .cool
            outfit = String(localized: "Jacket or light coat")
            detail = String(localized: "Mornings and evenings feel cool. Bring a jacket.")
        case 16..<24:
            index = .comfortable
            outfit = String(localized: "Long sleeves or a light jacket")
            detail = String(localized: "Conditions feel comfortable. Layers make it easier to adjust.")
        case 24..<29:
            index = .light
            outfit = String(localized: "T-shirt or lightweight long sleeves")
            detail = String(localized: "Conditions feel mild. Choose light, breathable clothing.")
        default:
            index = .hot
            outfit = String(localized: "Light summer clothing")
            detail = String(localized: "It feels hot. Stay ventilated, hydrated, and protected from the sun.")
        }

        var extra = detail
        // Open-Meteo includes snow, ice and thunderstorms in this value.
        let unsuitable = [56, 57, 66, 67, 71, 73, 75, 77, 85, 86, 95, 96, 99]
        if let probability = current.precipitationProbability, probability >= 60,
           current.temperature > 1, current.windGust < 60,
           (current.snowfall ?? 0) == 0, !unsuitable.contains(current.weatherCode) {
            extra += " " + String(localized: "Rain is likely. Remember an umbrella.")
        }
        return ClothingAdvice(index: index, outfit: outfit, detail: extra)
    }
}

/// A calculated solar position. The calculation uses the selected location's
/// coordinates and the current time; it is not presented as a provider
/// observation. Sunrise and sunset remain provider-backed fields.
struct SolarPositionInfo: Equatable {
    var elevation: Double
    var azimuth: Double
    var morningGoldenHourStart: Date?
    var morningGoldenHourEnd: Date?
    var eveningGoldenHourStart: Date?
    var eveningGoldenHourEnd: Date?
}

enum SolarPositionCalculator {
    private static let degreesToRadians = Double.pi / 180
    private static let radiansToDegrees = 180 / Double.pi

    static func info(at date: Date, location: SavedLocation) -> SolarPositionInfo {
        let position = solarPosition(at: date, location: location)
        let goldenHours = goldenHours(for: date, location: location)
        return SolarPositionInfo(
            elevation: position.elevation,
            azimuth: position.azimuth,
            morningGoldenHourStart: goldenHours.morningStart,
            morningGoldenHourEnd: goldenHours.morningEnd,
            eveningGoldenHourStart: goldenHours.eveningStart,
            eveningGoldenHourEnd: goldenHours.eveningEnd
        )
    }

    static func solarPosition(at date: Date, location: SavedLocation) -> (elevation: Double, azimuth: Double) {
        let julianDate = date.timeIntervalSince1970 / 86_400 + 2_440_587.5
        let daysSinceJ2000 = julianDate - 2_451_545.0
        let meanLongitude = normalizedDegrees(280.460 + 0.9856474 * daysSinceJ2000)
        let meanAnomaly = normalizedDegrees(357.528 + 0.9856003 * daysSinceJ2000) * degreesToRadians
        let eclipticLongitude = normalizedDegrees(
            meanLongitude + 1.915 * sin(meanAnomaly) + 0.020 * sin(2 * meanAnomaly)
        ) * degreesToRadians
        let obliquity = (23.439 - 0.0000004 * daysSinceJ2000) * degreesToRadians

        let rightAscension = atan2(cos(obliquity) * sin(eclipticLongitude), cos(eclipticLongitude)) * radiansToDegrees
        let declination = asin(sin(obliquity) * sin(eclipticLongitude)) * radiansToDegrees
        let siderealHours = normalizedHours(18.697374558 + 24.06570982441908 * daysSinceJ2000)
        let localSiderealDegrees = normalizedDegrees(siderealHours * 15 + location.longitude)
        // `rightAscension` is already expressed in degrees. Multiplying it by
        // 15 a second time moves the Sun to the wrong part of the sky.
        let hourAngle = normalizedDegrees(localSiderealDegrees - rightAscension) * degreesToRadians
        let latitude = location.latitude * degreesToRadians
        let declinationRadians = declination * degreesToRadians

        let elevation = asin(
            sin(latitude) * sin(declinationRadians)
                + cos(latitude) * cos(declinationRadians) * cos(hourAngle)
        ) * radiansToDegrees
        let azimuth = normalizedDegrees(
            atan2(
                sin(hourAngle),
                cos(hourAngle) * sin(latitude) - tan(declinationRadians) * cos(latitude)
            ) * radiansToDegrees + 180
        )
        return (elevation, azimuth)
    }

    private static func goldenHours(for date: Date, location: SavedLocation) -> (
        morningStart: Date?, morningEnd: Date?, eveningStart: Date?, eveningEnd: Date?
    ) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: location.timezoneIdentifier) ?? .current
        let startOfDay = calendar.startOfDay(for: date)
        let step: TimeInterval = 300
        var previousDate = startOfDay
        var previousElevation = solarPosition(at: previousDate, location: location).elevation
        var morningStart: Date?
        var morningEnd: Date?
        var eveningStart: Date?
        var eveningEnd: Date?

        guard let endOfDay = calendar.date(byAdding: .day, value: 1, to: startOfDay) else {
            return (nil, nil, nil, nil)
        }
        // A civil day can span 23, 24 or 25 hours at a clock change.
        while previousDate < endOfDay {
            let currentDate = min(previousDate.addingTimeInterval(step), endOfDay)
            let currentElevation = solarPosition(at: currentDate, location: location).elevation

            if morningStart == nil, previousElevation < -4, currentElevation >= -4 {
                morningStart = crossingDate(
                    previousDate: previousDate,
                    previousElevation: previousElevation,
                    currentDate: currentDate,
                    currentElevation: currentElevation,
                    threshold: -4
                )
            }
            if morningEnd == nil, previousElevation < 6, currentElevation >= 6 {
                morningEnd = crossingDate(
                    previousDate: previousDate,
                    previousElevation: previousElevation,
                    currentDate: currentDate,
                    currentElevation: currentElevation,
                    threshold: 6
                )
            }
            if eveningStart == nil, previousElevation >= 6, currentElevation < 6 {
                eveningStart = crossingDate(
                    previousDate: previousDate,
                    previousElevation: previousElevation,
                    currentDate: currentDate,
                    currentElevation: currentElevation,
                    threshold: 6
                )
            }
            if eveningEnd == nil, previousElevation >= -4, currentElevation < -4 {
                eveningEnd = crossingDate(
                    previousDate: previousDate,
                    previousElevation: previousElevation,
                    currentDate: currentDate,
                    currentElevation: currentElevation,
                    threshold: -4
                )
            }

            previousDate = currentDate
            previousElevation = currentElevation
        }
        return (morningStart, morningEnd, eveningStart, eveningEnd)
    }

    private static func crossingDate(
        previousDate: Date,
        previousElevation: Double,
        currentDate: Date,
        currentElevation: Double,
        threshold: Double
    ) -> Date {
        let span = currentElevation - previousElevation
        guard abs(span) > 0.0001 else { return currentDate }
        let fraction = min(max((threshold - previousElevation) / span, 0), 1)
        return previousDate.addingTimeInterval(currentDate.timeIntervalSince(previousDate) * fraction)
    }

    private static func normalizedDegrees(_ value: Double) -> Double {
        let result = value.truncatingRemainder(dividingBy: 360)
        return result >= 0 ? result : result + 360
    }

    private static func normalizedHours(_ value: Double) -> Double {
        let result = value.truncatingRemainder(dividingBy: 24)
        return result >= 0 ? result : result + 24
    }
}

enum WeatherAdvisoryLevel: String, Codable, Equatable {
    case warning
    case caution
}

struct WeatherAdvisory: Identifiable, Codable, Equatable {
    var id: String
    var title: String
    var detail: String
    var symbolName: String
    var level: WeatherAdvisoryLevel
    var isOfficial: Bool
}

enum WeatherAdvisoryBuilder {
    static func make(from snapshot: WeatherSnapshot, at now: Date = Date(), system: MeasurementSystem = .metric) -> [WeatherAdvisory] {
        var advisories = snapshot.alerts.filter { $0.startDate <= now && $0.endDate > now }.map { alert in
            WeatherAdvisory(
                id: "official-\(alert.id.uuidString)",
                title: alert.title,
                detail: String(localized: "Official Alert"),
                symbolName: "exclamationmark.triangle.fill",
                level: .warning,
                isOfficial: true
            )
        }

        let current = snapshot.current
        let condition = WeatherCodeMapper.description(
            for: current.weatherCode,
            isDay: current.isDay,
            visibility: current.visibility
        )
        switch current.weatherCode {
        case 95:
            advisories.append(
                WeatherAdvisory(
                    id: "thunderstorm",
                    title: condition,
                    detail: String(localized: "Thunderstorms are present in the current forecast. Seek shelter and avoid exposed areas."),
                    symbolName: "cloud.bolt.rain.fill",
                    level: .warning,
                    isOfficial: false
                )
            )
        case 96, 99:
            advisories.append(
                WeatherAdvisory(
                    id: "hail",
                    title: condition,
                    detail: String(localized: "Thunderstorms or hail are present in the current forecast. Seek shelter and avoid exposed areas."),
                    symbolName: "cloud.bolt.rain.fill",
                    level: .warning,
                    isOfficial: false
                )
            )
        case 56, 57, 66, 67:
            advisories.append(
                WeatherAdvisory(
                    id: "freezing-precipitation",
                    title: condition,
                    detail: String(localized: "Freezing precipitation may make roads and walkways slippery."),
                    symbolName: "thermometer.snowflake",
                    level: .warning,
                    isOfficial: false
                )
            )
        case 71, 73, 75, 77, 85, 86:
            advisories.append(
                WeatherAdvisory(
                    id: "snow",
                    title: condition,
                    detail: String(localized: "Snowfall may reduce visibility and travel safety."),
                    symbolName: "cloud.snow.fill",
                    level: .caution,
                    isOfficial: false
                )
            )
        default:
            break
        }

        let maximumGust = max(
            current.windGust,
            snapshot.hours(from: now).compactMap(\.windGust).max() ?? current.windGust
        )
        if maximumGust >= 60 {
            advisories.append(
                WeatherAdvisory(
                    id: "strong-wind",
                    title: String(localized: "Wind Gusts"),
                    detail: L10n.format("Wind gusts may reach %@.", maximumGust.formattedSpeed(system: system)),
                    symbolName: "wind",
                    level: .caution,
                    isOfficial: false
                )
            )
        }

        if let peakProbability = snapshot.peakPrecipitationProbability(at: now), peakProbability >= 80 {
            advisories.append(
                WeatherAdvisory(
                    id: "precipitation-chance",
                    title: String(localized: "Precipitation Chance"),
                    detail: L10n.format("The chance of precipitation reaches %@ in the next 24 hours.", peakProbability.percent),
                    symbolName: "drop.fill",
                    level: .caution,
                    isOfficial: false
                )
            )
        }

        if current.visibility < 1 {
            advisories.append(
                WeatherAdvisory(
                    id: "low-visibility",
                    title: String(localized: "Haze / Low Visibility"),
                    detail: L10n.format("Visibility is down to %@. Take care when traveling.", current.visibility.formattedDistance(system: system)),
                    symbolName: "eye.slash.fill",
                    level: .caution,
                    isOfficial: false
                )
            )
        }

        var unique = [WeatherAdvisory]()
        var seen = Set<String>()
        for advisory in advisories where seen.insert(advisory.id).inserted {
            unique.append(advisory)
        }
        return Array(unique.prefix(3))
    }
}

struct WeatherSnapshot: Codable, Equatable {
    var location: SavedLocation
    var timezoneIdentifier: String
    var current: CurrentConditions
    var hourly: [HourlyForecastPoint]
    var daily: [DailyForecastPoint]
    var airQuality: AirQualitySnapshot?
    var radar: RadarSnapshot
    var marine: MarineSnapshot?
    var alerts: [WeatherAlertItem]
    var alertAvailability: AlertAvailability? = nil
    var alertsCheckedAt: Date? = nil
    var sourceAttributions: [DataAttribution]? = nil
    var summary: WeatherSummary
    var updatedAt: Date
    /// Time at which this provider response was received by the app.
    /// `updatedAt` remains the source/model time when the provider exposes it.
    var fetchedAt: Date? = nil
    var source: String
    var isOffline: Bool
    var theme: WeatherTheme

}

enum WeatherSummaryBuilder {
    static func make(from snapshot: WeatherSnapshot, unit: TemperatureUnit = .celsius, at now: Date = Date()) -> WeatherSummary {
        let current = snapshot.current
        let nextDay = snapshot.hours(from: now)
        let maxGust = max(nextDay.compactMap(\.windGust).max() ?? current.windGust, current.windGust)
        let range = current.high - current.low
        let condition = WeatherCodeMapper.description(for: current.weatherCode, isDay: current.isDay, visibility: current.visibility)
        let unitSymbol = unit == .celsius ? "℃" : "℉"
        let formattedHigh = current.high.formattedTemperature(unit: unit)
        let formattedCurrent = current.temperature.formattedTemperature(unit: unit)
        let formattedFeelsLike = current.feelsLike.formattedTemperature(unit: unit)
        var headline = String(localized: "Today will be mostly \(condition), with a high of \(formattedHigh)\(unitSymbol).")
        if let first = nextDay.first(where: { $0.time > now && $0.precipitationProbability >= 60 }) {
            let time = formatHour(first.time, timezone: snapshot.timezoneIdentifier)
            headline += " " + L10n.format("Chance of precipitation at %1$@: %2$@.", time, first.precipitationProbability.percent)
        }

        var detailParts = [String(localized: "Currently \(formattedCurrent)\(unitSymbol), feels like \(formattedFeelsLike)\(unitSymbol).")]
        if let airQuality = snapshot.airQuality, let index = Int(exactly: airQuality.europeanAQI.rounded()) {
            detailParts.append(String(localized: "Air quality is \(airQuality.level), with an AQI of \(index)."))
        } else {
            detailParts.append(String(localized: "Air-quality data is currently unavailable."))
        }

        var insights = [String]()
        if current.temperature - current.low >= 6 {
            let displayRange = unit == .celsius ? range : range * 9 / 5
            let formattedRange = displayRange.formattedNumber(decimals: 0)
            insights.append(String(localized: "The day–night temperature range is about \(formattedRange)\(unitSymbol), so mornings and evenings will feel cooler."))
        }
        if let peakProbability = snapshot.peakPrecipitationProbability(at: now), peakProbability >= 60 {
            insights.append(L10n.format("The chance of precipitation reaches %@ in the next 24 hours.", peakProbability.percent))
        }
        if maxGust >= 30, let gust = Int(exactly: maxGust.rounded()) {
            insights.append(String(localized: "Wind gusts may reach \(gust) km/h. Coastal areas should monitor changing winds."))
        }
        if let uv = current.uvIndex, uv >= 6 {
            insights.append(String(localized: "Afternoon UV levels are high. Use sun protection for extended outdoor activity."))
        }
        let futureAverageHigh = snapshot.daily.map(\.high).average
        if let futureAverageHigh, current.high - futureAverageHigh >= 2 {
            let delta = unit == .celsius ? current.high - futureAverageHigh : (current.high - futureAverageHigh) * 9 / 5
            if let difference = Int(exactly: delta.rounded()) {
                insights.append(String(localized: "Today's high is about \(difference)\(unitSymbol) above the 10-day average."))
            }
        } else if let futureAverageHigh, futureAverageHigh - current.high >= 2 {
            let delta = unit == .celsius ? futureAverageHigh - current.high : (futureAverageHigh - current.high) * 9 / 5
            if let difference = Int(exactly: delta.rounded()) {
                insights.append(String(localized: "Today's high is about \(difference)\(unitSymbol) below the 10-day average."))
            }
        }
        if insights.isEmpty {
            insights.append(String(localized: "Weather conditions are stable, so planned activities can continue."))
        }

        return WeatherSummary(
            headline: headline,
            detail: detailParts.joined(separator: " "),
            insights: insights,
            hasAlert: !WeatherAdvisoryBuilder.make(from: snapshot, at: now).isEmpty
        )
    }

    private static func formatHour(_ date: Date, timezone: String) -> String {
        WeatherDateFormatterCache.string(
            from: date,
            template: "j",
            timezone: TimeZone(identifier: timezone) ?? .autoupdatingCurrent
        )
    }
}

private extension Array where Element == Double {
    var average: Double? {
        guard !isEmpty else { return nil }
        return reduce(0, +) / Double(count)
    }
}
