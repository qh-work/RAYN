import SwiftUI

struct HomeAirQuality: View {
    let snapshot: WeatherSnapshot
    @Environment(AppState.self) private var appState

    var body: some View {
        let reading = snapshot.airQuality.flatMap { $0.europeanAQI.isFinite && $0.europeanAQI >= 0 ? $0 : nil }
        let loading = appState.weather.isRefreshing(.airQuality)
        let missing = loading ? String(localized: "Updating…") : String(localized: "No reading")
        let index = String(localized: "European AQI")
        let items = reading?.pollutants.prefix(3) ?? []
        let concentrations = items.map { $0.title + " " + $0.value.formattedNumber() }.joined(separator: "   ·   ")
        let spoken = items.map { $0.title + " " + $0.value.formattedNumber() + " " + $0.unit }
        let value = reading.map { ([index + " " + $0.europeanAQI.formattedNumber(), $0.level] + spoken).joined(separator: ", ") }
        HomeMetric(symbol: "aqi.medium", title: String(localized: "Air Quality"), detail: reading == nil ? nil : index,
                   value: value ?? missing, identifier: "air-summary", action: { appState.select(scene: .airQuality) }) {
            if let reading {
                let aqi = reading.europeanAQI
                let colors = (0..<6).map { Color(hex: AirQualitySnapshot.colorCode(for: Double($0 * 20 + 10))) }
                VStack(alignment: .leading, spacing: 5) {
                    Text(aqi.formattedNumber() + " – " + reading.level)
                        .tvType(32, .medium).singleLine()
                    if let item = items.first {
                        Text(concentrations + " " + item.unit).tvType(21).singleLine()
                            .foregroundStyle(.white.opacity(0.91))
                    }
                    Spacer(minLength: 0)
                    // The open-ended sixth band uses the same midpoint as on the AQI page.
                    HomeIndexBar(marker: aqi <= 100 ? aqi / 120 : 11.0 / 12, colors: colors)
                }
            } else {
                Text(missing).tvType(27).singleLine()
            }
        }
    }
}

struct HomeUV: View {
    let current: CurrentConditions
    let today: DailyForecastPoint?
    let openConditions: () -> Void

    var body: some View {
        let uv = current.uvIndex.flatMap { $0.isFinite && $0 >= 0 ? $0.rounded() : nil }
        let peak = today?.uvIndex.flatMap { $0.isFinite && $0 >= 0 ? L10n.format("Peak %@", $0.rounded().formattedNumber()) : nil }
        let missing = String(localized: "No reading")
        let value = [uv?.formattedNumber() ?? missing, uv.map(level), peak].compactMap { $0 }.joined(separator: ", ")
        HomeMetric(symbol: "sun.max", title: String(localized: "UV Index"), value: value,
                   identifier: "uv-summary", action: openConditions) {
            VStack(alignment: .leading, spacing: 0) {
                if let uv {
                    Text(uv.formattedNumber()).tvType(42).singleLine()
                    Text(level(uv)).tvType(23, .medium).singleLine()
                    Spacer(minLength: 3)
                    HomeIndexBar(marker: uv / 12, colors: [
                        Color(hex: 0x56D880), Color(hex: 0xF3D653), Color(hex: 0xFFA441),
                        Color(hex: 0xFF5245), Color(hex: 0xCB70FF)
                    ])
                } else {
                    Text(missing).tvType(23).singleLine()
                }
                if let peak {
                    Spacer(minLength: 3)
                    Text(peak).tvType(20).singleLine().foregroundStyle(.white.opacity(0.9))
                }
            }
        }
    }

    private func level(_ value: Double) -> String {
        switch value {
        case ..<3: return String(localized: "Low")
        case ..<6: return String(localized: "Moderate")
        case ..<8: return String(localized: "High")
        case ..<11: return String(localized: "Very High")
        default: return String(localized: "Extreme")
        }
    }
}

private struct HomeIndexBar: View {
    let marker: Double
    let colors: [Color]

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing))
                    .frame(height: 5)
                Circle().fill(.white)
                    .overlay(Circle().strokeBorder(Color.raynInk, lineWidth: 2))
                    .frame(width: 13, height: 13)
                    .offset(x: (geometry.size.width - 5) * min(1, max(0, marker)) - 4)
            }
        }
        .frame(height: 13)
        .accessibilityHidden(true)
    }
}

struct HomeSolar: View {
    let today: DailyForecastPoint?
    let clock: WeatherClock
    let now: Date
    @Environment(AppState.self) private var appState

    var body: some View {
        let sunrise = today?.sunrise
        let sunset = today?.sunset
        let rise = sunset == nil || sunrise.map { now < $0 } == true
        let event = rise ? sunrise : sunset
        let name = rise ? String(localized: "Sunrise") : String(localized: "Sunset")
        let pair = (rise ? sunset : sunrise).map {
            (rise ? String(localized: "Sunset") : String(localized: "Sunrise")) + " " + clock.time($0)
        }
        let daylight = String(localized: "Daylight")
        let duration = DaylightInterval.label(today?.daylight)
        let reading = event.map { clock.time($0) } ?? (duration == "—" ? String(localized: "No reading") : duration)
        let secondary = pair ?? (event != nil && duration != "—" ? daylight + " " + duration : nil)
        let spoken = event.map { clock.spokenTime($0) } ?? reading
        let value = [spoken, secondary].compactMap { $0 }.joined(separator: ", ")
        let active = appState.visibleScenes.contains(.astronomy)
        HomeMetric(symbol: rise ? "sunrise.fill" : "sunset.fill", title: event == nil ? daylight : name,
                   value: value, identifier: "sun-summary", action: active ? { appState.select(scene: .astronomy) } : nil) {
            VStack(alignment: .leading, spacing: 0) {
                Text(reading).tvType(event == nil ? 27 : 40).singleLine(0.63)
                if let interval = DaylightInterval(sunrise: sunrise, sunset: sunset),
                   let day = clock.calendar.dateInterval(of: .day, for: now) {
                    HomeDaylightArc(interval: interval, day: day, now: now)
                        .padding(.horizontal, -20)
                } else {
                    Spacer(minLength: 0)
                }
                if let secondary {
                    Text(secondary).tvType(20).singleLine(0.64)
                }
            }
        }
    }
}

/// A time scale aligned with the two reported solar events. Use the actual
/// local day interval so the marker stays correct on a 23- or 25-hour day.
private struct HomeDaylightArc: View {
    let interval: DaylightInterval
    let day: DateInterval
    let now: Date

    var body: some View {
        Canvas { context, size in
            let horizon = size.height * 0.6
            func position(_ date: Date) -> CGFloat {
                date.timeIntervalSince(day.start) / day.duration
            }
            let rise = position(interval.sunrise)
            let set = position(interval.sunset)
            guard set > rise else { return }
            func point(_ time: CGFloat) -> CGPoint {
                let height: CGFloat
                if time < rise {
                    height = -0.28 * sin(.pi / 2 * (rise - time) / rise)
                } else if time > set {
                    height = -0.28 * sin(.pi / 2 * (time - set) / (1 - set))
                } else {
                    height = 0.44 * sin(.pi * (time - rise) / (set - rise))
                }
                return CGPoint(x: size.width * time, y: horizon - height * size.height)
            }
            var line = Path()
            line.move(to: CGPoint(x: 0, y: horizon))
            line.addLine(to: CGPoint(x: size.width, y: horizon))
            context.stroke(line, with: .color(.white.opacity(0.48)), lineWidth: 1)
            for (from, to, daylight) in [(CGFloat.zero, rise, false), (rise, set, true), (set, CGFloat(1), false)] {
                let start = max(0, from)
                let end = min(1, to)
                guard end > start else { continue }
                var path = Path()
                path.move(to: point(start))
                for i in 1...48 { path.addLine(to: point(start + (end - start) * CGFloat(i) / 48)) }
                let tint: Color = daylight ? .white.opacity(0.55) : .black.opacity(0.28)
                context.stroke(path, with: .color(tint), lineWidth: 4)
            }
            let marker = point(position(now))
            for radius: CGFloat in [12, 8, 5] {
                let dot = CGRect(x: marker.x - radius, y: marker.y - radius, width: radius * 2, height: radius * 2)
                context.fill(Path(ellipseIn: dot), with: .color(.white.opacity(radius == 5 ? 1 : 0.16)))
            }
        }
        .accessibilityHidden(true)
    }
}

struct HomeWind: View {
    let current: CurrentConditions
    let system: MeasurementSystem
    let openConditions: () -> Void

    var body: some View {
        let speed = current.windSpeed.formattedSpeed(system: system)
        let gusts = current.windGust.map { String(localized: "Wind Gusts") + " " + $0.formattedSpeed(system: system) }
        let bearing = current.windDirection
        let direction = String(localized: "Wind Direction") + " " + bearing.compassDirection
        let blowing = current.windSpeed > 0 && bearing.isFinite
        let value = [speed, blowing ? direction : nil, gusts].compactMap { $0 }.joined(separator: ", ")
        HomeMetric(symbol: "wind", title: String(localized: "Wind"), value: value,
                   identifier: "wind-summary", action: openConditions) {
            HomeWindDial(direction: blowing ? bearing : nil, speed: speed)
        }
    }
}

/// A bearing names the source of the wind. The arrow points away from it,
/// leaving the centre of the instrument clear for the speed and unit.
private struct HomeWindDial: View {
    let direction: Double?
    let speed: String

    var body: some View {
        GeometryReader { geometry in
            let size = min(geometry.size.width, geometry.size.height)
            ZStack {
                ticks
                Text("N").offset(y: -size * 0.327)
                Text("S").offset(y: size * 0.327)
                Text("W").offset(x: -size * 0.327)
                Text("E").offset(x: size * 0.327)
                if let separator = speed.lastIndex(of: " ") {
                    VStack(spacing: 0) {
                        Text(String(speed[..<separator])).tvType(26, .medium)
                        Text(String(speed[speed.index(after: separator)...])).tvType(16, .medium)
                    }
                    .frame(width: size * 0.45)
                } else {
                    Text(speed).tvType(22).frame(width: size * 0.45)
                }
            }
            .tvType(15, .medium).singleLine()
            .frame(width: size, height: size)
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .accessibilityHidden(true)
    }

    private var ticks: some View {
        Canvas { context, size in
            let radius = min(size.width, size.height) / 2
            context.translateBy(x: size.width / 2, y: size.height / 2)
            for index in 0..<72 {
                let cardinal = index.isMultiple(of: 18)
                var tick = Path()
                tick.move(to: CGPoint(x: 0, y: 1 - radius))
                tick.addLine(to: CGPoint(x: 0, y: (cardinal ? 10 : 6) - radius))
                context.stroke(tick, with: .color(.white.opacity(cardinal ? 0.86 : 0.33)), lineWidth: 1.5)
                context.rotate(by: .degrees(5))
            }
            guard let direction else { return }
            context.rotate(by: .degrees(direction))
            let source = CGRect(x: -4, y: -radius, width: 8, height: 8)
            context.fill(Path(ellipseIn: source), with: .color(.white))
            // Extend the needle inward only where it clears the cardinal letters.
            let angle = abs(direction.truncatingRemainder(dividingBy: 90))
            if min(angle, 90 - angle) > 16 {
                var needle = Path()
                for sign: CGFloat in [-1, 1] {
                    needle.move(to: CGPoint(x: 0, y: radius * 0.64 * sign))
                    needle.addLine(to: CGPoint(x: 0, y: (radius - 4) * sign))
                }
                context.stroke(needle, with: .color(.white), lineWidth: 2)
            }
            var tip = Path()
            tip.move(to: CGPoint(x: 0, y: radius))
            tip.addLine(to: CGPoint(x: -7, y: radius - 12))
            tip.addLine(to: CGPoint(x: 0, y: radius - 9))
            tip.addLine(to: CGPoint(x: 7, y: radius - 12))
            tip.closeSubpath()
            context.fill(tip, with: .color(.white))
        }
    }
}

struct HomeHumidity: View {
    let current: CurrentConditions
    let unit: TemperatureUnit
    let openConditions: () -> Void
    @Environment(AppState.self) private var appState

    var body: some View {
        let dew = String(localized: "Dew Point") + " " + current.dewPoint.degrees(unit)
        let amount = current.precipitation.formattedPrecipitation(system: appState.settings.measurementSystem)
        let rain = String(localized: "Precipitation") + " " + amount
        let value = [current.relativeHumidity.percent, dew, rain].joined(separator: ", ")
        HomeMetric(symbol: "drop", title: String(localized: "Humidity"), value: value,
                   identifier: "humidity-summary", action: openConditions) {
            VStack(alignment: .leading, spacing: 0) {
                Text(current.relativeHumidity.percent).tvType(44).singleLine()
                Text(dew).tvType(22, .medium).singleLine()
                Spacer(minLength: 0)
                Text(rain).tvType(20).singleLine().foregroundStyle(.white.opacity(0.9))
            }
        }
    }
}

private struct HomeMetric<Reading: View>: View {
    let symbol: String
    let title: String
    var detail: String?
    let value: String
    let identifier: String
    let action: (() -> Void)?
    @ViewBuilder var reading: Reading

    var body: some View {
        let panel = VStack(alignment: .leading, spacing: 0) {
            HomeHeading(symbol: symbol, title: title, detail: detail, inset: 0).frame(height: 48)
            reading.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(HomePanel())

        if let action {
            Button(action: action) { panel }
                .buttonStyle(FocusButtonStyle(radius: 24, inset: 0))
                .accessibilityLabel(Text(title))
                .accessibilityValue(Text(value))
                .accessibilityIdentifier(identifier)
        } else {
            panel.accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(title))
                .accessibilityValue(Text(value))
        }
    }
}
