import SwiftUI

struct AirQualityScene: View {
    let snapshot: WeatherSnapshot
    @Environment(AppState.self) private var appState
    @State private var metric: AirMetric = .aqi
    @FocusState private var focusedMetric: AirMetric?

    var body: some View {
        if let air = snapshot.airQuality {
            let hours = AirHours(air, clock: appState.settings.clock(for: snapshot))
            GeometryReader { geometry in
                let width = geometry.size.width
                let height = geometry.size.height
                VStack(spacing: height * 0.04) {
                    HStack(spacing: width * 0.0375) {
                        Button { select(.aqi) } label: {
                            IndexReadout(air: air)
                        }
                        .buttonStyle(FocusButtonStyle(radius: 26, inset: -10))
                        .frame(width: width * 0.3825)
                        .focused($focusedMetric, equals: .aqi)
                        .accessibilityLabel("European AQI")
                        .accessibilityValue(Text(verbatim: "\(air.europeanAQI.formattedNumber()) · \(air.level) · \(air.advice)"))
                        .accessibilityHint("Show hourly trend")
                        .accessibilityAddTraits(metric == .aqi ? .isSelected : [])
                        .accessibilityIdentifier("air-index")
                        Rule(vertical: true)
                        pollutants(air, hours: hours)
                    }
                    .frame(maxHeight: .infinity)
                    .focusSection()

                    VStack(spacing: height * 0.026) {
                        Rule()
                        AirTrend(hours: hours, metric: metric)
                    }
                    .frame(height: height * 0.342)
                }
                .padding(.vertical, height * 0.041)
                .background {
                    // The six readings sit over the bright part of the sky.
                    EllipticalGradient(colors: [Color(hex: 0x051425).opacity(0.35), .clear],
                                       center: UnitPoint(x: 0.76, y: 0.40),
                                       startRadiusFraction: 0, endRadiusFraction: 0.44)
                        .padding(.horizontal, -width * 0.061)
                        .padding(.vertical, -height * 0.15)
                        .allowsHitTesting(false)
                }
            }
            .onChange(of: focusedMetric) { _, newValue in
                if newValue != nil { appState.noteFocusInteraction() }
            }
        } else if appState.weather.isRefreshing(.airQuality) {
            ProgressView("Updating…").tvType(30)
        } else {
            VStack(spacing: 28) {
                Image(systemName: "aqi.medium").tvType(68).accessibilityHidden(true)
                Text("Air-quality data is currently unavailable.").tvType(37, .medium)
                Button { appState.weather.refresh([.airQuality], force: true) } label: {
                    ActionLabel(title: String(localized: "Retry"), symbol: "arrow.clockwise")
                }
                .buttonStyle(FocusButtonStyle(radius: 32, inset: 0, filled: true))
                .accessibilityIdentifier("air-retry")
            }
        }
    }

    private func select(_ metric: AirMetric) {
        self.metric = metric
        appState.noteFocusInteraction()
    }

    private func pollutants(_ air: AirQualitySnapshot, hours: AirHours) -> some View {
        let readings = air.pollutants
        return VStack(spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Text("Pollutants").tvType(31, .medium).accessibilityAddTraits(.isHeader)
                Spacer()
                Text(verbatim: AirMetric.unit).tvType(25).foregroundStyle(.white.opacity(0.82))
            }
            HStack(spacing: 50) {
                ForEach(0..<3, id: \.self) { column in
                    VStack(spacing: 14) {
                        cell(AirMetric.rows[0][column], readings: readings, hours: hours)
                        Rule()
                        cell(AirMetric.rows[1][column], readings: readings, hours: hours)
                    }
                }
            }
        }
    }

    private func cell(_ key: AirMetric, readings: [PollutantValue], hours: AirHours) -> some View {
        let value = readings.first { $0.key == key.rawValue }?.value
        let active = key == metric
        return Button { select(key) } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    Text(verbatim: key.title).tvType(29, .medium).layoutPriority(1)
                        .foregroundStyle(active ? Color.raynIce : .white)
                    Text(key.name).tvType(23).foregroundStyle(.white.opacity(0.92))
                }
                .singleLine(0.67)
                HStack(spacing: 12) {
                    Text(key.format(value)).tvType(54, .light).monospacedDigit().singleLine()
                    Spacer(minLength: 0)
                    AirTrace(metric: key, values: hours.values(for: key), active: active)
                        .frame(maxWidth: 96, maxHeight: 43)
                }
                .frame(maxWidth: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .overlay(alignment: .leading) {
                if active {
                    Capsule().fill(Color.raynIce).frame(width: 3)
                        .padding(.vertical, 28).offset(x: -16).accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(FocusButtonStyle(radius: 20, inset: -9))
        .focused($focusedMetric, equals: key)
        .accessibilityLabel(Text(verbatim: "\(key.title) · \(key.name)"))
        .accessibilityValue(Text(key.description(value)))
        .accessibilityHint("Show hourly trend")
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier("air-pollutant-" + key.rawValue)
    }
}

private enum AirMetric: String {
    case aqi, pm25, pm10, o3, no2, so2, co

    static let unit = "μg/m³"
    static let rows: [[AirMetric]] = [[.pm25, .pm10, .o3], [.no2, .so2, .co]]

    var title: String {
        switch self {
        case .aqi: return String(localized: "AQI")
        case .pm25: return "PM2.5"
        case .pm10: return "PM10"
        case .o3: return "O₃"
        case .no2: return "NO₂"
        case .so2: return "SO₂"
        case .co: return "CO"
        }
    }

    var name: String {
        switch self {
        case .aqi: return String(localized: "European AQI")
        case .pm25: return String(localized: "Fine particles")
        case .pm10: return String(localized: "Inhalable particles")
        case .o3: return String(localized: "Ozone")
        case .no2: return String(localized: "Nitrogen dioxide")
        case .so2: return String(localized: "Sulphur dioxide")
        case .co: return String(localized: "Carbon monoxide")
        }
    }

    func format(_ value: Double?) -> String {
        value?.formattedNumber(decimals: self == .aqi ? 0 : 1) ?? "—"
    }

    func detail(_ value: Double) -> String {
        self == .aqi ? AirQualitySnapshot.level(for: value) : Self.unit
    }

    func description(_ value: Double?) -> String {
        guard let value else { return String(localized: "No reading") }
        return "\(format(value)) \(detail(value))"
    }

    func color(_ value: Double) -> Color {
        self == .aqi ? Color(hex: AirQualitySnapshot.colorCode(for: value)) : .raynIce
    }
}

/// The index, all six charts and the 24 focus targets share the same instants.
/// A skipped timestamp leaves its column empty, including across DST changes.
private struct AirHours {
    let points: [AirQualityPoint]
    let labels: [String]
    let timestamps: [String]

    init(_ air: AirQualitySnapshot, clock: WeatherClock) {
        let readings = Dictionary((air.hourly ?? []).map { ($0.time, $0) }, uniquingKeysWith: { first, _ in first })
        points = (0..<24).map { offset in
            let date = air.updatedAt.addingTimeInterval(TimeInterval(offset * 3600))
            return readings[date] ?? AirQualityPoint(time: date, value: nil)
        }
        labels = points.map { clock.time($0.time) }
        let stamps = zip(points, labels).map { point, time in
            point.time.formatted(.shortWeekday, timezoneIdentifier: clock.timezoneIdentifier) + " " + time
        }
        // During the autumn clock change a local hour occurs twice. Only
        // those ambiguous times need the offset in the readout and VoiceOver.
        let zone = clock.calendar.timeZone
        let counts = stamps.reduce(into: [String: Int]()) { $0[$1, default: 0] += 1 }
        timestamps = zip(points, stamps).map { point, stamp in
            guard counts[stamp] == 2 else { return stamp }
            let offset = zone.secondsFromGMT(for: point.time)
            return stamp + String(format: " UTC%@%02d:%02d", offset < 0 ? "−" : "+",
                                  abs(offset) / 3600, abs(offset) % 3600 / 60)
        }
    }

    func values(for metric: AirMetric) -> [Double?] {
        points.map { point in
            let value = metric == .aqi ? point.value : point.concentrations?[metric.rawValue]
            guard let value, value.isFinite, value >= 0 else { return nil }
            return value
        }
    }
}

private struct IndexReadout: View {
    let air: AirQualitySnapshot
    @Environment(\.raynLayoutScale) private var scale
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                Text("European AQI").tvType(31, .medium).singleLine()
                Spacer(minLength: 0)
                ZStack {
                    dial.accessibilityHidden(true)
                    VStack(spacing: 0) {
                        Spacer(minLength: 0)
                        Text(air.europeanAQI.formattedNumber())
                            .tvType(126, .thin).singleLine(0.55)
                            .frame(width: geometry.size.width * 0.48, height: geometry.size.height * 0.33)
                        Text(air.level)
                            .tvType(40, .medium).singleLine(0.62)
                            .foregroundStyle(AirMetric.aqi.color(air.europeanAQI))
                            .frame(width: geometry.size.width * 0.53, height: geometry.size.height * 0.115)
                    }
                }
                .frame(height: geometry.size.height * 0.63)
                Spacer(minLength: 0)
                Text(air.advice).tvType(26).foregroundStyle(.white.opacity(0.93))
                    .lineLimit(3).minimumScaleFactor(0.74).multilineTextAlignment(.center)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
    }

    private var dial: some View {
        let index = air.europeanAQI
        let selected = AirMetric.aqi.color(index)
        let highContrast = contrast == .increased
        return Canvas { context, size in
            let unit = min(size.width / 590, size.height / 288)
            let center = CGPoint(x: size.width / 2, y: size.height - 21 * unit)
            func position(_ fraction: Double, _ radius: CGFloat) -> CGPoint {
                CGPoint(x: center.x - radius * unit * cos(.pi * fraction),
                        y: center.y - radius * unit * sin(.pi * fraction))
            }
            for band in 0..<6 {
                let color = AirMetric.aqi.color(Double(20 * band + 10))
                let start = Double(180 + band * 30)
                var arc = Path()
                arc.addArc(center: center, radius: 218 * unit,
                           startAngle: .degrees(start + (band == 0 ? 0 : 1.9)),
                           endAngle: .degrees(start + (band == 5 ? 30 : 28.1)), clockwise: false)
                context.stroke(arc, with: .color(color.opacity(color == selected || highContrast ? 1 : 0.82)),
                               style: StrokeStyle(lineWidth: 8 * unit, lineCap: .round))
            }
            for tick in 0...60 where tick <= 50 || tick == 60 {
                let major = tick.isMultiple(of: 10)
                let fraction = Double(tick) / 60
                var rule = Path()
                rule.move(to: position(fraction, 203))
                rule.addLine(to: position(fraction, major ? 189 : 196))
                context.stroke(rule, with: .color(.white.opacity(highContrast ? 1 : major ? 0.72 : 0.36)),
                               lineWidth: (major ? 2 : 1.5) * unit)
                if major {
                    let value = tick == 60 ? "+" : String(tick * 2)
                    let label = Text(verbatim: value).font(.system(size: 22 * scale))
                    context.draw(label, at: position(fraction, 251))
                }
            }
            // Values above 100 all belong to an open-ended final band.
            let marker = position(index <= 100 ? index / 120 : 11.0 / 12, 218)
            context.fill(airDot(marker, 21 * unit), with: .color(selected.opacity(0.2)))
            context.fill(airDot(marker, 14 * unit), with: .color(.white))
            context.fill(airDot(marker, 10 * unit), with: .color(.raynInk))
            context.fill(airDot(marker, 6 * unit), with: .color(selected))
        }
    }
}

private func airDot(_ point: CGPoint, _ radius: CGFloat) -> Path {
    Path(ellipseIn: CGRect(x: point.x - radius, y: point.y - radius, width: 2 * radius, height: 2 * radius))
}

private struct AirTrend: View {
    let hours: AirHours
    let metric: AirMetric
    @Environment(AppState.self) private var appState
    @FocusState private var focus: Date?
    @State private var selection: Date?

    var body: some View {
        let values = hours.values(for: metric)
        let selected = hours.points.firstIndex { $0.time == (focus ?? selection) } ?? 0
        let available = values.contains { $0 != nil }
        VStack(alignment: .leading, spacing: 15) {
            HStack(alignment: .firstTextBaseline, spacing: 20) {
                Text("Next 24 Hours").tvType(31, .medium).accessibilityAddTraits(.isHeader)
                Text(verbatim: metric.title).tvType(25).foregroundStyle(.white.opacity(0.84))
                if metric != .aqi {
                    Text(verbatim: AirMetric.unit).tvType(25).foregroundStyle(.white.opacity(0.82))
                }
                Spacer(minLength: 18)
                if available {
                    Text(hours.timestamps[selected]).tvType(26).foregroundStyle(.white.opacity(0.84))
                    if let value = values[selected] {
                        Text(metric.format(value)).tvType(35, .medium)
                        Text(metric.detail(value)).tvType(28, .medium).foregroundStyle(metric.color(value))
                    } else {
                        Text("No reading").tvType(26)
                    }
                }
            }
            .monospacedDigit().singleLine().accessibilityElement(children: .combine)
            if available {
                ZStack {
                    targets(values, selected: selected)
                    VStack(spacing: 0) {
                        AirTrace(metric: metric, values: values, selected: selected)
                        Rule()
                        axis(selected).frame(height: 42)
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
                .padding(.horizontal, 20)
            } else {
                Text("No hourly data is available").tvType(29)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityIdentifier("air-hour-unavailable")
            }
        }
        .onChange(of: focus) { _, date in
            if let date {
                selection = date
                appState.noteFocusInteraction()
            }
        }
    }

    private func targets(_ values: [Double?], selected: Int) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(hours.points.enumerated()), id: \.element.id) { index, point in
                Button {
                    selection = point.time
                    appState.noteFocusInteraction()
                } label: {
                    Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .buttonStyle(FocusButtonStyle(radius: 14, inset: 1))
                .focused($focus, equals: point.time)
                .accessibilityLabel(Text(hours.timestamps[index] + " · " + metric.name))
                .accessibilityValue(Text(metric.description(values[index])))
                .accessibilityAddTraits(index == selected ? .isSelected : [])
                .accessibilityIdentifier("air-hour")
            }
        }
        .focusSection()
    }

    private func axis(_ selected: Int) -> some View {
        GeometryReader { geometry in
            let step = geometry.size.width / CGFloat(hours.points.count)
            ForEach(hours.points.indices, id: \.self) { index in
                if AirTrace.isTick(index) {
                    Text(hours.labels[index])
                        .tvType(22, index == selected ? .medium : .regular)
                        .monospacedDigit().singleLine()
                        .foregroundStyle(.white.opacity(index == selected ? 1 : 0.8))
                        .frame(width: step * 1.86)
                        .position(x: step * (CGFloat(index) + 0.5), y: geometry.size.height * 0.64)
                }
            }
        }
    }
}

/// One path per contiguous run. Both the overview sparklines and the selected
/// series preserve holes, including isolated valid observations.
private struct AirTrace: View {
    let metric: AirMetric
    let values: [Double?]
    var selected: Int? = nil
    var active = false
    @Environment(\.raynLayoutScale) private var scale
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    static func isTick(_ index: Int) -> Bool { index.isMultiple(of: 3) || index == 23 }

    var body: some View {
        let mini = selected == nil
        let valid = values.compactMap { $0 }
        let maximum = valid.max() ?? 0
        let minimum = valid.min() ?? 0
        let span = max(maximum - minimum, metric == .aqi ? 40 : max(1, maximum * 0.25))
        let low = max(0, minimum - (span - (maximum - minimum)) / 2)
        let tint = active ? Color.raynIce : Color.white.opacity(contrast == .increased ? 1 : 0.67)
        return Canvas { context, size in
            let step = size.width / CGFloat(mini ? 23 : 24)
            let base = size.height * 0.91
            let range = size.height * (mini ? 0.82 : 0.68)
            let colors = values.map { metric.color($0 ?? 0) }
            let ink: GraphicsContext.Shading = mini ? .color(tint) : .linearGradient(
                Gradient(colors: colors), startPoint: CGPoint(x: step / 2, y: 0),
                endPoint: CGPoint(x: size.width - step / 2, y: 0)
            )
            let points: [CGPoint] = values.enumerated().map { index, value in
                let fraction = ((value ?? low) - low) / span
                return CGPoint(x: step * (CGFloat(index) + (mini ? 0 : 0.5)), y: base - range * fraction)
            }

            var index = 0
            while index < values.count {
                guard values[index] != nil else { index += 1; continue }
                let start = index
                while index + 1 < values.count && values[index + 1] != nil { index += 1 }
                if start != index {
                    var path = Path()
                    path.addLines(Array(points[start...index]))
                    if !mini && !reduceTransparency {
                        var area = path
                        area.addLine(to: CGPoint(x: points[index].x, y: size.height))
                        area.addLine(to: CGPoint(x: points[start].x, y: size.height))
                        area.closeSubpath()
                        context.fill(area, with: .linearGradient(
                            Gradient(colors: [Color.raynIce.opacity(0.16), .clear]),
                            startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                    }
                    context.stroke(path, with: ink, style: StrokeStyle(
                        lineWidth: mini ? 2.5 : 3.8, lineCap: .round, lineJoin: .round
                    ))
                } else if mini {
                    context.fill(airDot(points[start], 2), with: ink)
                }
                index += 1
            }
            guard let selected else { return }
            for (i, point) in points.enumerated() {
                let picked = i == selected
                if picked || Self.isTick(i) {
                    var guide = Path()
                    guide.move(to: point)
                    guide.addLine(to: CGPoint(x: point.x, y: size.height))
                    context.stroke(guide, with: .color(.white.opacity(picked ? 0.65 : 0.23)),
                                   style: StrokeStyle(lineWidth: picked ? 2 : 1, dash: picked ? [] : [3, 4]))
                }
                if Self.isTick(i) {
                    let label = Text(metric.format(values[i])).font(.system(size: 23 * scale, weight: .medium))
                    context.draw(label, at: CGPoint(x: point.x, y: max(14 * scale, point.y - 29 * scale)))
                }
                guard values[i] != nil else { continue }
                if picked {
                    context.fill(airDot(point, 17), with: .color(.white.opacity(0.14)))
                    context.fill(airDot(point, 11), with: .color(.white))
                }
                context.fill(airDot(point, picked ? 7 : 4), with: .color(colors[i]))
            }
        }
        .accessibilityHidden(true)
    }
}
