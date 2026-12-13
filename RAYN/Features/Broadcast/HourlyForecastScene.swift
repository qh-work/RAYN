import SwiftUI

/// One horizontal focus lane for the entire day. The mark, detail readout,
/// temperatures and precipitation/wind columns share the same x coordinate.
struct HourlyForecastScene: View {
    let snapshot: WeatherSnapshot
    var initialHour: Date?
    @Environment(AppState.self) private var appState
    @FocusState private var focusedHour: Date?
    @State private var selectedHour: Date?

    var body: some View {
        TimelineView(.everyMinute) { time in
            let points = snapshot.hours(from: time.date)
            let selection = focusedHour ?? selectedHour ?? initialHour
            if let selected = points.first(where: { $0.time == selection }) ?? points.first {
                GeometryReader { geometry in
                    VStack(spacing: 22) {
                        HourReadout(point: selected, clock: appState.settings.clock(for: snapshot))
                            .frame(height: geometry.size.height * 0.235)
                        Rule()
                        legend
                        HourlyPlot(points: points, selected: selected.time, settings: appState.settings,
                                   clock: appState.settings.clock(for: snapshot), focus: $focusedHour) { date in
                            selectedHour = date
                            appState.noteFocusInteraction()
                        }
                        .defaultFocus($focusedHour, initialHour, priority: initialHour == nil ? .automatic : .userInitiated)
                    }
                    .padding(.top, 20)
                    .padding(.bottom, 32)
                }
            } else {
                Text("No hourly data is available").tvType(35)
            }
        }
        .task {
            guard let initialHour else { return }
            selectedHour = initialHour
            await Task.yield()
            if !Task.isCancelled { focusedHour = initialHour }
        }
        .onChange(of: focusedHour) { _, date in
            guard let date else { return }
            selectedHour = date
            appState.noteFocusInteraction()
        }
    }

    private var legend: some View {
        HStack(spacing: 34) {
            KeyMark(color: .white, title: String(localized: "Temperature"))
            KeyMark(color: .raynGold, title: String(localized: "Feels Like"), dashed: true)
            Spacer(minLength: 10)
            KeyMark(color: .raynIce, title: String(localized: "Precipitation Chance"), bars: true)
            KeyMark(color: .raynMint, title: String(localized: "Wind Speed"), bars: true)
        }
        .tvType(23)
        .foregroundStyle(.white.opacity(0.84))
        .singleLine()
    }
}

private struct HourReadout: View {
    let point: HourlyForecastPoint
    let clock: WeatherClock
    @Environment(AppState.self) private var appState

    var body: some View {
        let settings = appState.settings
        HStack(spacing: 35) {
            VStack(alignment: .leading, spacing: 8) {
                Text(point.time.formatted(.weekday, timezoneIdentifier: clock.timezoneIdentifier))
                    .tvType(26).foregroundStyle(.white.opacity(0.75))
                Text(clock.time(point.time)).tvType(54, .medium).monospacedDigit()
            }
            .frame(width: 262, alignment: .leading)
            HStack(spacing: 22) {
                WeatherSymbol(code: point.weatherCode, isDay: point.isDay, size: 72, visibility: point.visibility)
                TemperatureText(value: point.temperature, unit: settings.temperatureUnit, fontSize: 128)
                VStack(alignment: .leading, spacing: 9) {
                    Text(WeatherCodeMapper.description(for: point.weatherCode, isDay: point.isDay, visibility: point.visibility))
                        .tvType(36, .medium)
                    Text(String(localized: "Feels Like") + " " + point.apparentTemperature.degrees(settings.temperatureUnit))
                        .tvType(25).foregroundStyle(.white.opacity(0.75))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 34) {
                MetricTile(symbol: "drop", title: "Precipitation Chance", value: point.precipitationProbability.percent, accent: .raynIce)
                MetricTile(symbol: "cloud.rain", title: "Precipitation",
                           value: point.precipitation.formattedPrecipitation(system: settings.measurementSystem))
                MetricTile(symbol: "wind", title: "Wind Speed",
                           value: point.windSpeed.formattedSpeed(system: settings.measurementSystem), accent: .raynMint)
            }
            .frame(maxWidth: .infinity)
        }
        .singleLine(0.64)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("hour-readout")
    }
}

private struct KeyMark: View {
    let color: Color
    let title: String
    var dashed = false
    var bars = false

    var body: some View {
        HStack(spacing: 12) {
            if bars {
                Capsule().fill(color).frame(width: 11, height: 24)
            } else {
                HStack(spacing: 5) {
                    ForEach(0..<(dashed ? 3 : 1), id: \.self) { _ in
                        Capsule().fill(color).frame(width: dashed ? 9 : 34, height: 3)
                    }
                }
            }
            Text(title)
        }
    }
}

private struct HourlyPlot: View {
    let points: [HourlyForecastPoint]
    let selected: Date
    let settings: AppSettings
    let clock: WeatherClock
    let focus: FocusState<Date?>.Binding
    let open: (Date) -> Void

    var body: some View {
        let windScale = PlotScale(points.map(\.windSpeed), minimumSpan: 20, includeZero: true)
        let tempScale = PlotScale(points.flatMap { [$0.temperature, $0.apparentTemperature] }, minimumSpan: 5)
        GeometryReader { geo in
            let width = geo.size.width / CGFloat(max(1, points.count))
            let height = geo.size.height
            ZStack(alignment: .topLeading) {
                if let index = points.firstIndex(where: { $0.time == selected }) {
                    RoundedRectangle(cornerRadius: 18).fill(.white.opacity(0.105))
                        .frame(width: width, height: height)
                        .offset(x: width * CGFloat(index))
                }

                TemperatureCurves(points: points, selected: selected, scale: tempScale)
                    .frame(height: height * 0.46)
                    .offset(y: height * 0.09)
                    .accessibilityHidden(true)

                HStack(spacing: 0) {
                    ForEach(points) { p in
                        let active = p.time == selected
                        Button { open(p.time) } label: {
                            VStack(spacing: 0) {
                                Text(p.temperature.degrees(settings.temperatureUnit))
                                    .tvType(24, active ? .semibold : .regular).singleLine()
                                    .frame(height: height * 0.09)
                                Spacer(minLength: 0)
                                WeatherSymbol(code: p.weatherCode, isDay: p.isDay, size: 35, visibility: p.visibility)
                                    .frame(height: height * 0.11)
                                HStack(alignment: .bottom, spacing: 5) {
                                    Capsule().fill(Color.raynIce.opacity(active ? 1 : 0.67))
                                        .frame(width: 12, height: p.precipitationProbability / 100 * height * 0.17)
                                    Capsule().fill(Color.raynMint.opacity(active ? 1 : 0.63))
                                        .frame(width: 12, height: windScale.fraction(p.windSpeed) * height * 0.17)
                                }
                                .frame(height: height * 0.2, alignment: .bottom)
                                Rule()
                                Text(hourLabel(p.time)).tvType(22, active ? .semibold : .regular)
                                    .singleLine(0.6).monospacedDigit()
                                    .foregroundStyle(.white.opacity(active ? 1 : 0.72))
                                    .frame(height: height * 0.12)
                            }
                            .padding(.horizontal, 3)
                            .frame(width: width, height: height)
                        }
                        .buttonStyle(FocusButtonStyle(radius: 18, inset: 0))
                        .focused(focus, equals: p.time)
                        .accessibilityLabel(Text(clock.spokenTime(p.time) + "  " + WeatherCodeMapper.description(for: p.weatherCode, isDay: p.isDay, visibility: p.visibility)))
                        .accessibilityValue(Text(accessibleValues(p)))
                        .accessibilityIdentifier("hour-point")
                        .accessibilityAddTraits(active ? .isSelected : [])
                    }
                }
                .focusSection()
            }
        }
    }

    private func hourLabel(_ date: Date) -> String {
        let hour = clock.calendar.component(.hour, from: date)
        if clock.calendar.component(.minute, from: date) != 0 { return clock.time(date) }
        if clock.format == .twentyFourHour { return String(format: "%02d", hour) }
        return WeatherDateFormatterCache.string(from: date, template: "ha", timezone: clock.calendar.timeZone)
    }

    private func accessibleValues(_ point: HourlyForecastPoint) -> String {
        [
            point.temperature.degrees(settings.temperatureUnit),
            String(localized: "Feels Like") + " " + point.apparentTemperature.degrees(settings.temperatureUnit),
            String(localized: "Precipitation Chance") + " " + point.precipitationProbability.percent,
            point.windDirection.compassDirection + " " + point.windSpeed.formattedSpeed(system: settings.measurementSystem)
        ].joined(separator: ", ")
    }
}

private struct TemperatureCurves: View {
    let points: [HourlyForecastPoint]
    let selected: Date
    let scale: PlotScale

    var body: some View {
        Canvas { context, size in
            let width = size.width / CGFloat(max(1, points.count))
            func position(_ index: Int, _ value: Double) -> CGPoint {
                CGPoint(x: width * (CGFloat(index) + 0.5), y: size.height * (0.9 - 0.8 * scale.fraction(value)))
            }
            func curve(_ key: KeyPath<HourlyForecastPoint, Double>) -> Path {
                var path = Path()
                for (i, p) in points.enumerated() {
                    let dest = position(i, p[keyPath: key])
                    if i == 0 { path.move(to: dest) }
                    else {
                        let start = position(i - 1, points[i-1][keyPath: key])
                        let mid = (start.x + dest.x) / 2
                        path.addCurve(to: dest, control1: CGPoint(x: mid, y: start.y), control2: CGPoint(x: mid, y: dest.y))
                    }
                }
                return path
            }

            let line = curve(\.temperature)
            var area = line
            area.addLine(to: CGPoint(x: size.width - width / 2, y: size.height))
            area.addLine(to: CGPoint(x: width / 2, y: size.height))
            area.closeSubpath()
            context.fill(area, with: .linearGradient(
                Gradient(colors: [Color.raynIce.opacity(0.22), .clear]), startPoint: .zero,
                endPoint: CGPoint(x: 0, y: size.height)
            ))
            context.stroke(curve(\.apparentTemperature), with: .color(.raynGold),
                           style: StrokeStyle(lineWidth: 2.8, lineCap: .round, dash: [5, 8]))
            context.stroke(line, with: .color(.white), lineWidth: 3)
            for (i, point) in points.enumerated() {
                let p = position(i, point.temperature)
                let radius: CGFloat = point.time == selected ? 8.5 : 4
                let marker = Path(ellipseIn: CGRect(x: p.x - radius, y: p.y - radius, width: 2 * radius, height: 2 * radius))
                context.fill(marker, with: .color(.white))
            }
        }
    }
}
