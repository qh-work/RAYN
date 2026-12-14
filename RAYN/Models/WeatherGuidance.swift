import Foundation

/// Use elapsed time so that a clock change or missing hours cannot extend
/// a six-hour outlook into a later part of the day.
extension WeatherSnapshot {
    func nextSixHours(at now: Date) -> [HourlyForecastPoint] {
        let end = now.addingTimeInterval(6 * 3600)
        return hourly.filter { $0.time > now && $0.time <= end }.sorted { $0.time < $1.time }
    }

    func clothingAdvice(at now: Date) -> ClothingAdvice {
        var observed = currentConditions(at: now)
        let calendar = WeatherClock(timezoneIdentifier: timezoneIdentifier, format: .twentyFourHour).calendar
        if !calendar.isDate(updatedAt, inSameDayAs: now) {
            // On a midnight crossing the current reading can still belong to
            // yesterday. Never use yesterday's high/low to advise on layers.
            let today = daily.first { calendar.isDate($0.date, inSameDayAs: now) }
            observed.high = today?.high ?? observed.temperature
            observed.low = today?.low ?? observed.temperature
        }
        return ClothingAdviceBuilder.make(from: observed, upcoming: nextSixHours(at: now))
    }
}

enum ClothingIndex: String, Equatable {
    case cold, cool, comfortable, light, hot, unavailable

    var title: String {
        switch self {
        case .cold: return String(localized: "Cold")
        case .cool: return String(localized: "Cool")
        case .comfortable: return String(localized: "Comfortable")
        case .light: return String(localized: "Mild")
        case .hot: return String(localized: "Hot")
        case .unavailable: return String(localized: "No reading")
        }
    }

    var symbolName: String {
        switch self {
        case .cold: return "snowflake"
        case .cool, .comfortable, .light, .unavailable: return "tshirt.fill"
        case .hot: return "sun.max.fill"
        }
    }
}

struct ClothingAdvice: Equatable {
    var index: ClothingIndex
    var outfit: String
    var detail: String
}

private enum Exposure {
    static func strongWind(_ speed: Double, _ gust: Double?) -> Bool {
        if speed.isFinite && speed >= 50 { return true }
        guard let gust, gust.isFinite else { return false }
        return gust >= 60
    }

    static func icy(_ code: Int) -> Bool { [56, 57, 66, 67].contains(code) }
    static func storm(_ code: Int) -> Bool { [95, 96, 99].contains(code) }
    static func snowy(_ code: Int) -> Bool { [71, 73, 75, 77, 85, 86].contains(code) }
}

enum ClothingAdviceBuilder {
    static func make(from current: CurrentConditions, upcoming: [HourlyForecastPoint] = []) -> ClothingAdvice {
        let apparent = current.clothingTemperature
        guard apparent.isFinite else {
            return ClothingAdvice(index: .unavailable, outfit: String(localized: "No reading"),
                                  detail: String(localized: "Weather data is loading."))
        }
        let index: ClothingIndex
        let outfit: String
        let detail: String
        switch apparent {
        case ..<8:
            index = .cold
            outfit = String(localized: "Heavy coat or down jacket")
            detail = String(localized: "It feels cold. Keep warm, especially in the morning and evening.")
        case ..<16:
            index = .cool
            outfit = String(localized: "Jacket or light coat")
            detail = String(localized: "Mornings and evenings feel cool. Bring a jacket.")
        case ..<24:
            index = .comfortable
            outfit = String(localized: "Long sleeves or a light jacket")
            detail = String(localized: "Conditions feel comfortable. Layers make it easier to adjust.")
        case ..<29:
            index = .light
            outfit = String(localized: "T-shirt or lightweight long sleeves")
            detail = String(localized: "Conditions feel mild. Choose light, breathable clothing.")
        default:
            index = .hot
            outfit = String(localized: "Breathable summer clothes")
            detail = String(localized: "It feels hot. Stay ventilated, hydrated, and protected from the sun.")
        }

        let codes = [current.weatherCode] + upcoming.map(\.weatherCode)
        let wind = Exposure.strongWind(current.windSpeed, current.windGust) ||
            upcoming.contains { Exposure.strongWind($0.windSpeed, $0.windGust) }
        let snow = codes.contains(where: Exposure.snowy) || (current.snowfall ?? 0) > 0 ||
            upcoming.contains { $0.snowfall > 0 }
        let ice = codes.contains(where: Exposure.icy)
        let storm = codes.contains(where: Exposure.storm)
        let rain = codes.contains { [51, 53, 55, 61, 63, 65, 80, 81, 82].contains($0) } ||
            (current.rain ?? 0) > 0 || current.precipitation > 0 || upcoming.contains { $0.precipitation > 0 }
        let likely = (current.precipitationProbability.map { (60...100).contains($0) } ?? false) ||
            upcoming.contains { (60...100).contains($0.precipitationProbability) }
        let uv = ([current.uvIndex] + upcoming.map(\.uvIndex)).contains { value in
            guard let value else { return false }
            return value.isFinite && value >= 3
        }

        var tips: [String] = []
        if snow || ice {
            tips.append(String(localized: "Wear waterproof shoes with good grip."))
        } else if storm {
            tips.append(String(localized: "Stay indoors during thunderstorms."))
        } else if wind {
            tips.append(String(localized: "Wear a windproof outer layer."))
        } else if likely && current.temperature > 1 && current.temperature.isFinite &&
                    current.windSpeed.isFinite && current.windGust?.isFinite == true &&
                    !upcoming.contains(where: { $0.temperature <= 1 && ($0.precipitation > 0 || $0.precipitationProbability >= 60) }) {
            tips.append(String(localized: "Rain is likely. Remember an umbrella."))
        } else if rain || likely {
            tips.append(String(localized: "Take a waterproof jacket."))
        }
        if (current.high - current.low).isFinite && current.high - current.low >= 10 {
            tips.append(String(localized: "Temperatures vary today. Dress in layers."))
        }
        if uv { tips.append(String(localized: "Wear a hat and sunscreen.")) }
        return ClothingAdvice(index: index, outfit: outfit, detail: tips.isEmpty ? detail : tips.joined(separator: " "))
    }
}

enum WeatherAdvisoryLevel: String, Codable, Equatable {
    case warning, caution
}

struct WeatherAdvisory: Identifiable, Codable, Equatable {
    var id: String
    var title: String
    var detail: String
    var symbolName: String
    var level: WeatherAdvisoryLevel
    var isOfficial: Bool
    /// A nil time denotes the current reading. Forecast times are absolute
    /// instants and stay attached to the original city across clock changes.
    var forecastTime: Date? = nil

    func timeLabel(at now: Date, clock: WeatherClock) -> String {
        guard let date = forecastTime else { return String(localized: "Now") }
        let localTime = clock.spokenTime(date)
        if clock.calendar.isDate(date, inSameDayAs: now) { return localTime }
        return clock.dayLabel(date, relativeTo: now) + " " + localTime
    }
}

enum WeatherAdvisoryBuilder {
    /// The 24-hour summary includes rain probability and official reports.
    /// The dedicated warning UI always uses the two separate feeds below.
    static func make(from snapshot: WeatherSnapshot, at now: Date = Date(),
                     system: MeasurementSystem = .metric, unit: TemperatureUnit = .celsius) -> [WeatherAdvisory] {
        var result = snapshot.activeAlerts(at: now).map { alert in
            WeatherAdvisory(id: "official-\(alert.id.uuidString)", title: alert.title,
                            detail: String(localized: "Official Alert"), symbolName: "exclamationmark.triangle.fill",
                            level: .warning, isOfficial: true)
        }
        result += risks(from: snapshot, at: now, system: system, unit: unit)
        if let peak = snapshot.peakPrecipitationProbability(at: now), (80...100).contains(peak) {
            result.append(WeatherAdvisory(
                id: "precipitation-chance", title: String(localized: "Precipitation Chance"),
                detail: L10n.format("The chance of precipitation reaches %@ in the next 24 hours.", peak.percent),
                symbolName: "drop.fill", level: .caution, isOfficial: false))
        }
        return result
    }

    /// Each category appears once, at the first reading which crosses its
    /// threshold. An official report never displaces a local risk or vice versa.
    static func risks(from snapshot: WeatherSnapshot, at now: Date, system: MeasurementSystem = .metric,
                      unit: TemperatureUnit = .celsius) -> [WeatherAdvisory] {
        var seen = Set<String>()
        var result: [WeatherAdvisory] = []
        func check(_ code: Int, temperature: Double, speed: Double, gust: Double?, at time: Date?) {
            func add(_ id: String, _ title: String, _ action: String, _ symbol: String,
                     _ level: WeatherAdvisoryLevel = .warning) {
                guard seen.insert(id).inserted else { return }
                result.append(WeatherAdvisory(id: id, title: title, detail: action, symbolName: symbol,
                                              level: level, isOfficial: false, forecastTime: time))
            }
            switch code {
            case 95:
                add("thunderstorm", String(localized: "Thunderstorm"),
                    String(localized: "Stay indoors during thunderstorms."), "cloud.bolt.rain.fill")
            case 96, 99:
                add("hail", String(localized: "Thunderstorm with Hail"),
                    String(localized: "Shelter indoors away from windows."), "cloud.hail.fill")
            case 56, 57, 66, 67:
                add("freezing-precipitation", String(localized: "Freezing Rain"),
                    String(localized: "Watch for ice on roads and paths. Delay travel if possible."), "thermometer.snowflake")
            case 65, 82:
                add("heavy-rain", String(localized: "Heavy rain"),
                    String(localized: "Avoid low ground and flooded roads."), "cloud.heavyrain.fill")
            case 75, 86:
                add("heavy-snow", String(localized: "Heavy snow"),
                    String(localized: "Allow extra travel time and watch for slippery roads."), "cloud.snow.fill")
            default: break
            }
            if Exposure.strongWind(speed, gust) {
                let gusting = gust.map { $0.isFinite && $0 >= 60 } ?? false
                let value = (gusting ? gust ?? speed : speed).formattedSpeed(system: system)
                let reading = gusting ? L10n.format("Wind gusts may reach %@.", value)
                                      : String(localized: "Wind Speed") + " " + value
                add("strong-wind", String(localized: "Strong wind"),
                    reading + " " + String(localized: "Keep away from trees and signs."), "wind", .caution)
            }
            if temperature.isFinite && temperature >= 35 {
                add("heat", String(localized: "Extreme heat") + " · " + temperature.degrees(unit),
                    String(localized: "Drink water and avoid strenuous activity in the heat."), "thermometer.sun.fill")
            }
            if temperature.isFinite && temperature <= -10 {
                add("cold", String(localized: "Extreme cold") + " · " + temperature.degrees(unit),
                    String(localized: "Cover exposed skin and limit time outdoors."), "thermometer.snowflake")
            }
        }
        let current = snapshot.current
        check(current.weatherCode, temperature: current.temperature, speed: current.windSpeed, gust: current.windGust, at: nil)
        if let visibility = current.visibility, (0..<1).contains(visibility) {
            let distance = visibility.formattedDistance(system: system)
            result.append(WeatherAdvisory(
                id: "low-visibility", title: String(localized: "Low visibility"),
                detail: L10n.format("Visibility is down to %@. Take care when traveling.", distance),
                symbolName: "eye.slash.fill", level: .caution, isOfficial: false))
        }
        for hour in snapshot.nextSixHours(at: now) {
            check(hour.weatherCode, temperature: hour.temperature, speed: hour.windSpeed,
                  gust: hour.windGust, at: hour.time)
        }
        return result
    }
}

/// A successful empty response expires independently of any individual
/// bulletin. A failed refresh may still leave an unexpired report to read.
enum OfficialAlertStatus: Equatable {
    case checking, unsupported, unavailable, expired, clear, active

    init(snapshot: WeatherSnapshot, at now: Date, refreshing: Bool) {
        switch snapshot.alertAvailability {
        case .unsupported: self = .unsupported
        case .unavailable: self = .unavailable
        case .none:
            if refreshing { self = .checking }
            else { self = snapshot.alertsCheckedAt == nil ? .unavailable : .expired }
        case .available:
            guard let checked = snapshot.alertsCheckedAt,
                  (0..<600).contains(now.timeIntervalSince(checked)) else {
                self = .expired
                return
            }
            if !snapshot.activeAlerts(at: now).isEmpty { self = .active }
            else if refreshing { self = .checking }
            else if snapshot.lastAlertEndedAt != nil ||
                snapshot.alerts.contains(where: { $0.endDate <= now }) { self = .expired }
            else { self = .clear }
        }
    }

    var title: String {
        switch self {
        case .checking: return String(localized: "Updating…")
        case .unsupported: return String(localized: "Official alerts are not supported for this location.")
        case .unavailable: return String(localized: "Alert updates unavailable")
        case .expired: return String(localized: "Alert information is out of date.")
        case .clear: return String(localized: "No active official alerts.")
        case .active: return String(localized: "Official Alerts")
        }
    }

    var canRetry: Bool { self == .unavailable || self == .expired }
}
