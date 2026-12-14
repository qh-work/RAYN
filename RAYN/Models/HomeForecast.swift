import Foundation

/// The home strip runs on absolute times. Only labels use local civil time,
/// so a sunset never displaces the wrong hour at midnight or on a DST change.
struct HomeForecast {
    struct Reading {
        let weatherCode: Int
        let visibility: Double?
        let isDay: Bool
        let temperature: Double
        let precipitationProbability: Double?
    }

    struct Slot: Identifiable {
        enum Kind: Hashable {
            case now
            case hour(Date)
            case solar(Date, sunrise: Bool, day: Date)
        }
        let id: Kind
        let title: String
        let reading: Reading?

        var time: Date? {
            switch id {
            case .now: return nil
            case .hour(let date), .solar(let date, _, _): return date
            }
        }

        var eventDay: Date? {
            if case .solar(_, _, let day) = id { return day }
            return nil
        }

        var sunrise: Bool? {
            if case .solar(_, let rise, _) = id { return rise }
            return nil
        }
    }

    let slots: [Slot]
    let headline: String

    init(snapshot: WeatherSnapshot, at now: Date, clock: WeatherClock, limit: Int) {
        let current = snapshot.currentConditions(at: now)
        let forecast = snapshot.hours(from: now, limit: max(7, limit), includeCurrent: false)
        let message = Trend(current: current, forecast: forecast, now: now)
        headline = message.text(clock: clock)
        let first = Slot(id: .now, title: String(localized: "Now"), reading: Reading(
            weatherCode: current.weatherCode, visibility: current.visibility, isDay: current.isDay, temperature: current.temperature,
            precipitationProbability: current.precipitationProbability
        ))
        var upcoming = forecast.map { point in
            Slot(id: .hour(point.time), title: clock.hourLabel(point.time), reading: Reading(
                weatherCode: point.weatherCode, visibility: point.visibility, isDay: point.isDay, temperature: point.temperature,
                precipitationProbability: point.precipitationProbability
            ))
        }
        for day in snapshot.days(from: now, limit: 2) {
            for (event, rise) in [(day.sunrise, true), (day.sunset, false)] {
                guard let event, event > now, let end = forecast.last, event <= end.time else { continue }
                upcoming.append(Slot(id: .solar(event, sunrise: rise, day: day.date), title: clock.time(event), reading: nil))
            }
        }
        // Keep the hourly point before a solar event on an exact hour.
        upcoming.sort { ($0.time ?? now) < ($1.time ?? now) }
        slots = Array(([first] + upcoming).prefix(max(0, limit)))
    }

    /// The title describes six consecutive forecast points. No precipitation
    /// duration is inferred from a single dry sample or from a gap in data.
    enum Trend: Equatable {
        case hourly, clear, overcast, continuedPrecipitation, continuedDrizzle, continuedSnow
        case clearing(Date), cloudier(Date), easing(Date), chance(Date, Double)

        init(current: CurrentConditions, forecast: [HourlyForecastPoint], now: Date) {
            self = .hourly
            let hours = Array(forecast.prefix(6))
            guard let first = hours.first, hours.count == 6, first.time > now,
                  first.time.timeIntervalSince(now) <= 3_600,
                  zip(hours, hours.dropFirst()).allSatisfy({ $1.time.timeIntervalSince($0.time) == 3_600 }) else { return }
            func dry(_ h: HourlyForecastPoint) -> Bool {
                h.weatherCode < 50 && h.precipitation == 0 && h.snowfall == 0 && h.precipitationProbability < 30
            }
            let wet = current.weatherCode >= 50 || current.precipitation > 0 || (current.snowfall ?? 0) > 0
            if wet {
                if let index = hours.indices.dropLast().first(where: { hours[$0...].allSatisfy(dry) }) {
                    self = .easing(hours[index].time)
                } else if hours.allSatisfy({ $0.precipitationProbability >= 50 && ($0.weatherCode >= 50 || $0.precipitation > 0 || $0.snowfall > 0) }) {
                    if hours.allSatisfy({ [51, 53, 55].contains($0.weatherCode) }) {
                        self = .continuedDrizzle
                    } else if hours.allSatisfy({ [71, 73, 75, 77, 85, 86].contains($0.weatherCode) }) {
                        self = .continuedSnow
                    } else {
                        self = .continuedPrecipitation
                    }
                }
                return
            }
            if let chance = hours.first(where: { $0.precipitationProbability >= 60 }) {
                self = .chance(chance.time, chance.precipitationProbability)
                return
            }
            guard hours.allSatisfy(dry), let visibility = current.visibility, visibility >= 5,
                  !hours.contains(where: { ($0.visibility ?? 5) < 5 }) else { return }
            if let index = hours.indices.dropLast().first(where: {
                let pair = hours[$0...($0 + 1)]
                let codes = pair.map(\.weatherCode)
                return (current.weatherCode <= 1 && codes.allSatisfy { (2...3).contains($0) })
                    || ((2...3).contains(current.weatherCode) && codes.allSatisfy { $0 <= 1 })
            }) {
                self = current.weatherCode <= 1 ? .cloudier(hours[index].time) : .clearing(hours[index].time)
            } else if current.weatherCode <= 1 && hours.allSatisfy({ $0.weatherCode <= 1 }) {
                self = .clear
            } else if current.weatherCode == 3 && hours.allSatisfy({ $0.weatherCode == 3 }) {
                self = .overcast
            }
        }

        func text(clock: WeatherClock) -> String {
            switch self {
            case .hourly: return String(localized: "Hourly Forecast")
            case .clear: return String(localized: "Mostly clear for the next 6 hours.")
            case .overcast: return String(localized: "Overcast for the next 6 hours.")
            case .continuedDrizzle: return String(localized: "Drizzle likely for the next 6 hours.")
            case .continuedSnow: return String(localized: "Snow likely for the next 6 hours.")
            case .continuedPrecipitation: return String(localized: "Precipitation likely to continue for the next 6 hours.")
            case .cloudier(let date): return L10n.format("Cloud cover increasing around %@.", clock.time(date))
            case .clearing(let date): return L10n.format("Skies clearing around %@.", clock.time(date))
            case .easing(let date): return L10n.format("Precipitation likely to ease around %@.", clock.time(date))
            case .chance(let date, let probability):
                return L10n.format("Chance of precipitation at %1$@: %2$@.", clock.time(date), probability.percent)
            }
        }
    }

    /// Absolute Celsius anchors give the same temperature the same tint
    /// across cities, regardless of the scale and of the unit preference.
    static func temperatureTint(_ celsius: Double) -> UInt {
        let anchors: [(Double, UInt)] = [
            (-20, 0xb2a2ff), (-5, 0x7db5ff), (3, 0x70d6ff), (9, 0x65e2ce),
            (16, 0xd5ec8f), (22, 0xffdb71), (30, 0xffa465), (39, 0xff736e)
        ]
        guard celsius.isFinite else { return 0xffffff }
        for ((a, from), (b, to)) in zip(anchors, anchors.dropFirst()) where celsius <= b {
            let fraction = max(0, (celsius - a) / (b - a))
            var rgb: UInt = 0
            for shift in [16, 8, 0] {
                let start = Double((from >> shift) & 0xff)
                let end = Double((to >> shift) & 0xff)
                rgb |= UInt((start + (end - start) * fraction).rounded()) << shift
            }
            return rgb
        }
        return 0xff736e
    }
}

extension WeatherClock {
    func hourLabel(_ time: Date, locale: Locale = .autoupdatingCurrent) -> String {
        // Some providers align hourly samples to UTC, even for :30 and :45 zones.
        guard calendar.component(.minute, from: time) == 0 else { return self.time(time, locale: locale) }
        return WeatherDateFormatterCache.hour(time, format: format, timezone: calendar.timeZone, locale: locale)
    }
}
