import Foundation
import Synchronization

extension Double {
    func formattedTemperature(unit: TemperatureUnit, decimals: Int = 0) -> String {
        let converted = unit == .celsius ? self : (self * 9 / 5) + 32
        let halfStep = 0.5 / pow(10.0, Double(decimals))
        return (abs(converted) < halfStep ? 0 : converted).formatted(.number.precision(.fractionLength(decimals)))
    }

    func formattedNumber(decimals: Int = 0) -> String {
        formatted(.number.precision(.fractionLength(decimals)))
    }

    func formattedSpeed(system: MeasurementSystem) -> String {
        let value = system == .metric ? self : self * 0.621371
        return "\(value.formattedNumber()) \(system == .metric ? "km/h" : "mph")"
    }

    func formattedDistance(system: MeasurementSystem, decimals: Int = 1) -> String {
        let value = system == .metric ? self : self * 0.621371
        return "\(value.formattedNumber(decimals: decimals)) \(system == .metric ? "km" : "mi")"
    }
}

enum WeatherDateTemplate {
    case time
    case monthDayTime
    case monthDay
    case weekday
    case fullDate
    case shortWeekday
    case hour

    var formatTemplate: String {
        switch self {
        case .time: return "Hm"
        case .monthDayTime: return "MdHm"
        case .monthDay: return "Md"
        case .weekday: return "EEEE"
        case .fullDate: return "yyyyMdEEEE"
        case .shortWeekday: return "EEE"
        case .hour: return "j"
        }
    }
}

extension Date {
    func formatted(
        _ template: WeatherDateTemplate,
        timezoneIdentifier: String,
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        WeatherDateFormatterCache.string(
            from: self,
            template: template.formatTemplate,
            timezone: TimeZone(identifier: timezoneIdentifier) ?? .autoupdatingCurrent,
            locale: locale
        )
    }
}

/// Reuses the small, stable set of localized date formatters used by the UI.
/// DateFormatter is not thread-safe, so lookup and formatting remain behind
/// one lock instead of returning shared formatter instances to callers.
enum WeatherDateFormatterCache {
    private struct Key: Hashable {
        let localeIdentifier: String
        let timezoneIdentifier: String
        let format: String
        let usesLocalizedTemplate: Bool
    }

    private static let formatters = Mutex([Key: DateFormatter]())

    static func string(
        from date: Date,
        template: String,
        timezone: TimeZone,
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        withFormatter(
            format: template,
            timezone: timezone,
            locale: locale,
            usesLocalizedTemplate: true
        ) { formatter in
            formatter.string(from: date)
        }
    }

    static func clock(_ date: Date, format: ClockFormat, timezone: TimeZone, locale: Locale) -> String {
        // The explicit in-app clock preference takes precedence over the
        // system default, including in a locale that normally uses 24 hours.
        let prefixPeriod = ["zh", "ko", "ja"].contains(locale.language.languageCode?.identifier ?? "")
        let twelveHour = prefixPeriod ? "a h:mm" : "h:mm a"
        return withFormatter(
            format: format == .twentyFourHour ? "HH:mm" : twelveHour,
            timezone: timezone, locale: locale, usesLocalizedTemplate: false
        ) { $0.string(from: date) }
    }

    static func hour(_ date: Date, format: ClockFormat, timezone: TimeZone, locale: Locale) -> String {
        let language = locale.language.languageCode?.identifier
        let suffix: String
        switch language {
        case "zh": suffix = locale.language.script?.identifier == "Hant" ? "時" : "时"
        case "ja": suffix = "時"
        case "ko": suffix = "시"
        case "fr": suffix = " h"
        default: suffix = ""
        }
        let clock: String
        if format == .twelveHour {
            clock = ["zh", "ja", "ko"].contains(language ?? "") ? "ah" : "h a"
        } else {
            clock = suffix.isEmpty ? "HH:mm" : "H'\(suffix)'"
        }
        return withFormatter(
            format: clock, timezone: timezone, locale: locale, usesLocalizedTemplate: false
        ) { $0.string(from: date) }
    }

    static func date(
        from value: String,
        format: String,
        timezone: TimeZone,
        locale: Locale = Locale(identifier: "en_US_POSIX")
    ) -> Date? {
        withFormatter(
            format: format,
            timezone: timezone,
            locale: locale,
            usesLocalizedTemplate: false
        ) { formatter in
            formatter.date(from: value)
        }
    }

    private static func withFormatter<Result>(
        format: String,
        timezone: TimeZone,
        locale: Locale,
        usesLocalizedTemplate: Bool,
        operation: (DateFormatter) -> Result
    ) -> Result {
        let key = Key(
            localeIdentifier: locale.identifier,
            timezoneIdentifier: timezone.identifier,
            format: format,
            usesLocalizedTemplate: usesLocalizedTemplate
        )

        return formatters.withLock { cache in
            if let formatter = cache[key] {
                return operation(formatter)
            }

            let formatter = DateFormatter()
            formatter.locale = locale
            formatter.timeZone = timezone
            if usesLocalizedTemplate {
                formatter.setLocalizedDateFormatFromTemplate(format)
            } else {
                formatter.calendar = Calendar(identifier: .gregorian)
                formatter.dateFormat = format
            }
            // Bound memory when switching through many cities and time zones.
            if cache.count >= 128 { cache.removeAll(keepingCapacity: true) }
            cache[key] = formatter
            return operation(formatter)
        }
    }
}
