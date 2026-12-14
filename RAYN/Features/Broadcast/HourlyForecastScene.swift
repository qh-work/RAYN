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
                        HourlyLegend()
                        HourlyPlot(columns: points.map(HourlyPlotColumn.init), selected: selected.time, settings: appState.settings,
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
}

struct HourlyLegend: View {
    var body: some View {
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

struct HourReadout: View {
    let point: HourlyForecastPoint
    let clock: WeatherClock
    @Environment(AppState.self) private var appState

    // The area above the clock normally identifies the day. During the
    // repeated hour, the UTC offset differentiates two identical wall times.
    private var timeNote: String {
        let time = clock.time(point.time)
        let spoken = clock.spokenTime(point.time)
        if spoken != time { return String(spoken.dropFirst(time.count + 1)) }
        return point.time.formatted(.weekday, timezoneIdentifier: clock.timezoneIdentifier)
    }

    var body: some View {
        let settings = appState.settings
        let digits = point.temperature.formattedTemperature(unit: settings.temperatureUnit).count
        let size: CGFloat = digits > 3 ? 94 : digits == 3 ? 110 : 128
        HStack(spacing: 35) {
            VStack(alignment: .leading, spacing: 8) {
                Text(timeNote)
                    .tvType(26).foregroundStyle(.white.opacity(0.75))
                Text(clock.time(point.time)).tvType(54, .medium).monospacedDigit()
            }
            .frame(width: 262, alignment: .leading)
            HStack(spacing: 22) {
                WeatherSymbol(code: point.weatherCode, isDay: point.isDay, size: 72, visibility: point.visibility)
                TemperatureText(value: point.temperature, unit: settings.temperatureUnit, fontSize: size)
                VStack(alignment: .leading, spacing: 9) {
                    Text(WeatherCodeMapper.description(for: point.weatherCode, isDay: point.isDay, visibility: point.visibility))
                        .tvType(34, .medium).lineLimit(2).minimumScaleFactor(0.64)
                        .multilineTextAlignment(.leading)
                    if let feelsLike = point.apparentTemperature {
                        Text(String(localized: "Feels Like") + " " + feelsLike.degrees(settings.temperatureUnit))
                            .tvType(25).foregroundStyle(.white.opacity(0.75))
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(alignment: .bottom, spacing: 24) {
                metric("drop", String(localized: "Precipitation Chance"), point.precipitationProbability.percent, .raynIce)
                metric("cloud.rain", String(localized: "Precipitation"),
                       point.precipitation.formattedPrecipitation(system: settings.measurementSystem), .white)
                metric("wind", String(localized: "Wind Speed"),
                       point.windSpeed.formattedSpeed(system: settings.measurementSystem), .raynMint)
            }
            .frame(maxWidth: .infinity)
        }
        .singleLine(0.64)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("hour-readout")
    }

    // Unlike the wider tiles on the daily page, three labels share half
    // the screen here. Keep their values aligned even if one title wraps.
    private func metric(_ symbol: String, _ title: String, _ value: String, _ accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: symbol).foregroundStyle(accent).accessibilityHidden(true)
                Text(title).lineLimit(2).minimumScaleFactor(0.66)
                    .multilineTextAlignment(.leading)
                    .foregroundStyle(.white.opacity(0.8))
            }
            .tvType(22, .medium)
            Text(value).tvType(34, .medium).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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

/// A gap has a position on the time axis but no reading or focus target.
struct HourlyPlotColumn: Identifiable {
    let id: Date
    let point: HourlyForecastPoint?

    init(_ point: HourlyForecastPoint) {
        id = point.time
        self.point = point
    }

    init(gapAt date: Date) {
        id = date
        point = nil
    }
}

struct HourlyPlot: View {
    let columns: [HourlyPlotColumn]
    let selected: Date
    let settings: AppSettings
    let clock: WeatherClock
    let focus: FocusState<Date?>.Binding
    var pointIdentifier = "hour-point"
    let open: (Date) -> Void

    var body: some View {
        let points = columns.compactMap(\.point)
        let windScale = PlotScale(points.map(\.windSpeed), minimumSpan: 20, includeZero: true)
        let tempScale = PlotScale(points.map(\.temperature) + points.compactMap(\.apparentTemperature), minimumSpan: 5)
        GeometryReader { geo in
            let width = geo.size.width / CGFloat(max(1, columns.count))
            let height = geo.size.height
            ZStack(alignment: .topLeading) {
                if let index = columns.firstIndex(where: { $0.point?.time == selected }) {
                    RoundedRectangle(cornerRadius: 18).fill(.white.opacity(0.105))
                        .frame(width: width, height: height)
                        .offset(x: width * CGFloat(index))
                }

                TemperatureCurves(columns: columns, selected: selected, scale: tempScale)
                    .frame(height: height * 0.46)
                    .offset(y: height * 0.09)
                    .accessibilityHidden(true)

                HStack(spacing: 0) {
                    ForEach(columns) { column in
                        if let point = column.point {
                            reading(point, width: width, height: height, windScale: windScale)
                        } else {
                            tick(column.id, active: false)
                                .foregroundStyle(.white.opacity(0.55))
                                .frame(width: width, height: height * 0.12)
                                .frame(height: height, alignment: .bottom)
                                .accessibilityHidden(true)
                        }
                    }
                }
                .focusSection()
            }
        }
    }

    private func reading(_ p: HourlyForecastPoint, width: CGFloat, height: CGFloat, windScale: PlotScale) -> some View {
        let active = p.time == selected
        return Button { open(p.time) } label: {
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
                tick(p.time, active: active)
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
        .accessibilityIdentifier(pointIdentifier)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func tick(_ date: Date, active: Bool) -> some View {
        let onHour = clock.calendar.component(.minute, from: date) == 0
        let splitPeriod = !onHour && clock.format == .twelveHour
        let label: String
        if splitPeriod {
            // A half-hour grid can otherwise truncate the 12-hour suffix.
            // In Japanese, Chinese and Korean the period comes first.
            label = clock.time(date).split(separator: " ", maxSplits: 1).joined(separator: "\n")
        } else if !onHour {
            label = clock.time(date)
        } else if clock.format == .twentyFourHour {
            label = String(format: "%02d", clock.calendar.component(.hour, from: date))
        } else {
            label = clock.hourLabel(date)
        }
        return Text(label).tvType(splitPeriod ? 20 : 22, active ? .semibold : .regular)
            .lineLimit(splitPeriod ? 2 : 1).minimumScaleFactor(0.6).allowsTightening(true)
            .multilineTextAlignment(.center).monospacedDigit()
    }

    private func accessibleValues(_ point: HourlyForecastPoint) -> String {
        [
            point.temperature.degrees(settings.temperatureUnit),
            point.apparentTemperature.map { String(localized: "Feels Like") + " " + $0.degrees(settings.temperatureUnit) },
            String(localized: "Precipitation Chance") + " " + point.precipitationProbability.percent,
            String(localized: "Precipitation") + " " + point.precipitation.formattedPrecipitation(system: settings.measurementSystem),
            point.windDirection.compassDirection + " " + point.windSpeed.formattedSpeed(system: settings.measurementSystem)
        ].compactMap { $0 }.joined(separator: ", ")
    }
}

private struct TemperatureCurves: View {
    let columns: [HourlyPlotColumn]
    let selected: Date
    let scale: PlotScale

    var body: some View {
        Canvas { context, size in
            let width = size.width / CGFloat(max(1, columns.count))
            func position(_ index: Int, _ value: Double) -> CGPoint {
                CGPoint(x: width * (CGFloat(index) + 0.5), y: size.height * (0.9 - 0.8 * scale.fraction(value)))
            }
            var area = Path()
            func curve(_ value: (HourlyForecastPoint) -> Double?, shade: Bool = false) -> Path {
                var path = Path()
                for (i, column) in columns.enumerated() {
                    guard let point = column.point, let current = value(point) else { continue }
                    let end = position(i, current)
                    guard i > 0, let prior = columns[i - 1].point, let previous = value(prior),
                          point.time.timeIntervalSince(prior.time) == 3_600 else {
                        path.move(to: end)
                        continue
                    }
                    let start = position(i - 1, previous)
                    let mid = (start.x + end.x) / 2
                    let first = CGPoint(x: mid, y: start.y)
                    let second = CGPoint(x: mid, y: end.y)
                    path.addCurve(to: end, control1: first, control2: second)
                    if shade {
                        // Close the fill under each measured interval. A
                        // single polygon would also paint across missing data.
                        area.move(to: start)
                        area.addCurve(to: end, control1: first, control2: second)
                        area.addLine(to: CGPoint(x: end.x, y: size.height))
                        area.addLine(to: CGPoint(x: start.x, y: size.height))
                        area.closeSubpath()
                    }
                }
                return path
            }

            let line = curve({ $0.temperature }, shade: true)
            context.fill(area, with: .linearGradient(
                Gradient(colors: [Color.raynIce.opacity(0.22), .clear]), startPoint: .zero,
                endPoint: CGPoint(x: 0, y: size.height)
            ))
            context.stroke(curve({ $0.apparentTemperature }), with: .color(.raynGold),
                           style: StrokeStyle(lineWidth: 2.8, lineCap: .round, dash: [5, 8]))
            context.stroke(line, with: .color(.white), lineWidth: 3)
            for (i, column) in columns.enumerated() {
                guard let point = column.point else { continue }
                let p = position(i, point.temperature)
                let radius: CGFloat = point.time == selected ? 8.5 : 4
                let marker = Path(ellipseIn: CGRect(x: p.x - radius, y: p.y - radius, width: 2 * radius, height: 2 * radius))
                context.fill(marker, with: .color(.white))
            }
        }
    }
}
