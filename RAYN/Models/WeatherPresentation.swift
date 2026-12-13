import Foundation

/// All labels and day boundaries belong to the place being viewed. Adding
/// calendar days instead of 86,400 seconds also works across clock changes.
struct WeatherClock: Equatable {
    let timezoneIdentifier: String
    let format: ClockFormat

    var calendar: Calendar {
        var result = Calendar(identifier: .gregorian)
        result.timeZone = TimeZone(identifier: timezoneIdentifier) ?? .gmt
        return result
    }

    func time(_ date: Date?, locale: Locale = .autoupdatingCurrent) -> String {
        guard let date else { return "—" }
        return WeatherDateFormatterCache.clock(
            date, format: format, timezone: calendar.timeZone, locale: locale
        )
    }

    /// An hour can occur twice when clocks go back. Only announce an
    /// offset when the other side of a transition has the same local time.
    func spokenTime(_ date: Date, locale: Locale = .autoupdatingCurrent) -> String {
        let label = time(date, locale: locale)
        let zone = calendar.timeZone
        let offset = zone.secondsFromGMT(for: date)
        for delta: TimeInterval in [-86_400, 86_400] {
            let other = zone.secondsFromGMT(for: date.addingTimeInterval(delta))
            if other != offset, zone.secondsFromGMT(for: date.addingTimeInterval(Double(offset - other))) == other {
                let sign = offset < 0 ? "-" : "+"
                return label + " UTC" + sign + String(format: "%02d:%02d", abs(offset) / 3600, abs(offset) % 3600 / 60)
            }
        }
        return label
    }

    func dayLabel(_ date: Date, relativeTo today: Date) -> String {
        if calendar.isDate(today, inSameDayAs: date) { return String(localized: "Today") }
        return date.formatted(.weekday, timezoneIdentifier: timezoneIdentifier)
    }

    func dateLabel(_ date: Date) -> String {
        WeatherDateFormatterCache.string(from: date, template: "MMMMdEEEE", timezone: calendar.timeZone)
    }

    func localNoons(startingAt date: Date, count: Int) -> [Date] {
        guard let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: date) else { return [] }
        return (0..<max(0, count)).compactMap { calendar.date(byAdding: .day, value: $0, to: noon) }
    }
}

extension AppSettings {
    func clock(for snapshot: WeatherSnapshot) -> WeatherClock {
        WeatherClock(timezoneIdentifier: snapshot.timezoneIdentifier, format: clockFormat)
    }
}

extension Double {
    func degrees(_ unit: TemperatureUnit) -> String {
        formattedTemperature(unit: unit) + "°"
    }

    var percent: String { formattedNumber() + "%" }

    func formattedPrecipitation(system: MeasurementSystem) -> String {
        system == .metric ? formattedNumber(decimals: 1) + " mm" : (self / 25.4).formattedNumber(decimals: 2) + " in"
    }

    func formattedHeight(system: MeasurementSystem) -> String {
        system == .metric ? formattedNumber(decimals: 1) + " m" : (self * 3.28084).formattedNumber(decimals: 1) + " ft"
    }

    var compassDirection: String {
        guard isFinite else { return "—" }
        let directions = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
        let octant = Int((truncatingRemainder(dividingBy: 360) / 45).rounded())
        return L10n.string(directions[(octant + 8) % 8])
    }
}

/// The dial is a time scale between the reported solar events. It does
/// not claim to plot physical altitude. Missing events (e.g. polar night)
/// are not replaced by arbitrary 06:00 / 18:00 defaults.
struct DaylightInterval: Equatable {
    let sunrise: Date
    let sunset: Date

    init?(sunrise: Date?, sunset: Date?) {
        guard let sunrise, let sunset, sunset > sunrise else { return nil }
        self.sunrise = sunrise
        self.sunset = sunset
    }

    var duration: TimeInterval { sunset.timeIntervalSince(sunrise) }

    func progress(at date: Date) -> Double {
        min(1, max(0, date.timeIntervalSince(sunrise) / duration))
    }

    static func label(_ duration: TimeInterval?) -> String {
        guard let duration, duration.isFinite, duration >= 0, duration <= 90_000 else { return "—" }
        let minutes = Int((duration / 60).rounded())
        return L10n.format("%lld hr %lld min", Int64(minutes / 60), Int64(minutes % 60))
    }
}

extension DailyForecastPoint {
    var daylight: TimeInterval? {
        daylightDuration ?? DaylightInterval(sunrise: sunrise, sunset: sunset)?.duration
    }
}

extension WeatherSnapshot {
    /// The providers pair an observation with its hourly precipitation
    /// probability. Retain the observation, but expire the hourly value on
    /// the provider's time grid, even before the next network refresh.
    func currentConditions(at date: Date) -> CurrentConditions {
        let hour = hourly.first { (0..<3_600).contains(date.timeIntervalSince($0.time)) }
        if let hour, current.precipitationProbability != nil,
           (0..<3_600).contains(updatedAt.timeIntervalSince(hour.time)) { return current }
        var result = current
        result.precipitationProbability = hour?.precipitationProbability
        return result
    }

    func peakPrecipitationProbability(at date: Date) -> Double? {
        let end = date.addingTimeInterval(86_400)
        let peak = hours(from: date).prefix { $0.time < end }.map(\.precipitationProbability).max()
        return [currentConditions(at: date).precipitationProbability, peak].compactMap { $0 }.max()
    }

    func activeAlerts(at date: Date) -> [WeatherAlertItem] {
        alerts.filter { $0.startDate <= date && $0.endDate > date }
    }

    /// A forecast can survive local midnight for up to one polling interval.
    /// Shift the day strip and solar events immediately, without relabelling
    /// yesterday as today.
    func days(from date: Date, limit: Int = 10) -> [DailyForecastPoint] {
        let clock = WeatherClock(timezoneIdentifier: timezoneIdentifier, format: .twentyFourHour)
        let start = clock.calendar.startOfDay(for: date)
        return Array(daily.lazy.filter { $0.date >= start }.prefix(max(0, limit)))
    }

    func hours(from date: Date, limit: Int = 24, includeCurrent: Bool = true) -> [HourlyForecastPoint] {
        // Use actual instants, not rounded local hours. This works at
        // half-hour UTC offsets and at both occurrences of a repeated hour.
        let start = date.addingTimeInterval(includeCurrent ? -3_600 : 0)
        return Array(hourly.lazy.filter { $0.time > start }.prefix(max(0, limit)))
    }
}

/// Normalization shared by the temperature ranges, hourly curve and
/// environmental charts. Constant series sit on the midline.
struct PlotScale: Equatable {
    let low: Double
    let high: Double

    init(_ values: [Double], minimumSpan: Double = 1, includeZero: Bool = false) {
        let finite = values.filter(\.isFinite)
        let minimum = finite.min() ?? 0
        let maximum = finite.max() ?? 0
        let span = max(0.0001, minimumSpan)
        if includeZero {
            low = min(0, minimum)
            high = max(maximum, low + span, 0)
        } else {
            let padding = max(0, span - (maximum - minimum)) / 2
            low = minimum - padding
            high = maximum + padding
        }
    }

    func fraction(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(1, max(0, (value - low) / (high - low)))
    }
}

extension AirQualitySnapshot {
    /// The timestamp is the provider's grid origin, which need not align
    /// with a local clock hour. Preserve gaps and both instants at a DST fold.
    func hours(from date: Date) -> [AirQualityPoint] {
        let elapsedHours = max(0, floor(date.timeIntervalSince(updatedAt) / 3_600))
        let start = updatedAt.addingTimeInterval(elapsedHours * 3_600)
        let readings = Dictionary((hourly ?? []).map { ($0.time, $0) }, uniquingKeysWith: { first, _ in first })
        return (0..<24).map { index in
            let time = start.addingTimeInterval(TimeInterval(index * 3_600))
            return readings[time] ?? AirQualityPoint(time: time, value: nil)
        }
    }

    static func colorCode(for value: Double) -> UInt {
        switch value {
        case ...20: return 0x8CDDBC
        case ...40: return 0xB9DF95
        case ...60: return 0xFFD28F
        case ...80: return 0xFFB687
        case ...100: return 0xF6877E
        default: return 0xCB9FE5
        }
    }
}

enum RAYNNightDimming {
    static let maxOpacity = 0.22
    static func opacity(isDay: Bool, enabled: Bool) -> Double { enabled && !isDay ? maxOpacity : 0 }
}

enum RadarPerformancePolicy {
    static let mapActivationDelayNanoseconds: UInt64 = 280_000_000
    static let initialPlaybackDelayNanoseconds: UInt64 = 900_000_000
    static let loadTimeoutNanoseconds: UInt64 = 20_000_000_000
}

enum ScenePerformancePolicy {
    static let fadeOutDuration = 0.06
    static let fadeInDuration = 0.11
}

extension MarineSnapshot {
    /// The service also sends past hours to reconstruct missing observations.
    /// Always enter detail on the value shown in the summary.
    var waveTimeline: [MarineForecastPoint] {
        let end = updatedAt.addingTimeInterval(86_400)
        let future = (hourly ?? []).filter { $0.time > updatedAt && $0.time < end }
        return [observation] + future.prefix(23)
    }

    var observation: MarineForecastPoint {
        MarineForecastPoint(time: updatedAt, waveHeight: waveHeight, waveDirection: waveDirection,
                            wavePeriod: wavePeriod, windWaveHeight: windWaveHeight, swellWaveHeight: swellWaveHeight,
                            seaSurfaceTemperature: seaSurfaceTemperature, oceanCurrentVelocity: oceanCurrentVelocity,
                            oceanCurrentDirection: oceanCurrentDirection, seaLevelHeight: seaLevelHeight)
    }
}

/// Bounded reading stops for the remote. Preserve the publisher's text,
/// including newlines and Unicode grapheme clusters. The conservative line
/// budget leaves room for wrapping on a TV using Far distance and Bold Text.
enum AlertTextLayout {
    static func sections(_ text: String) -> [String] {
        var sections: [String] = []
        var start = text.startIndex
        while start < text.endIndex {
            guard let first = text[start...].firstIndex(where: { !$0.isWhitespace }) else {
                if !sections.isEmpty { sections[sections.count - 1] += text[start...] }
                break
            }
            let end = boundary(in: text, from: first)
            sections.append(String(text[start..<end]))
            start = end
        }
        return sections
    }

    private static func boundary(in text: String, from first: String.Index) -> String.Index {
        let lines = 9
        let columns = 72
        var row = 0, width = 0
        var index = first
        var sentence: String.Index?
        var space: String.Index?
        var afterBreak = false
        while index < text.endIndex && row < lines {
            let character = text[index]
            let next = text.index(after: index)
            if character.isNewline {
                if afterBreak { return next }
                afterBreak = true
                width = 0
                row += 1
                if row >= lines / 2 { sentence = next }
            } else {
                // CJK, emoji and unusually wide Latin capitals get extra room.
                let units = switch character {
                case "\t": 4
                case "W", "M", "@": 2
                default: character.isASCII ? 1 : 2
                }
                if width + units > columns {
                    row += 1
                    if row == lines { break }
                    width = 0
                }
                width += units
                if character.isWhitespace {
                    if row >= lines / 2 { space = next }
                } else {
                    afterBreak = false
                    if row >= lines / 2 {
                        let ending = ".!?;".contains(character) && (next == text.endIndex || text[next].isWhitespace)
                        if ending || "。！？；".contains(character) { sentence = next }
                    }
                }
            }
            index = next
        }
        if index == text.endIndex { return index }
        return sentence ?? space ?? index
    }
}
