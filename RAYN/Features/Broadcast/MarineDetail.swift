import SwiftUI

struct MarineSummary: View {
    let marine: MarineSnapshot
    let clock: WeatherClock
    @Environment(AppState.self) private var appState

    var body: some View {
        let settings = appState.settings
        HStack(spacing: 28) {
            Image(systemName: "water.waves").tvType(38).foregroundStyle(Color.raynIce)
            Text("Marine").tvType(31, .medium)
            Text(marine.waveHeight.formattedHeight(system: settings.measurementSystem)).tvType(31, .medium)
            if let direction = marine.waveDirection { Text(direction.compassDirection).tvType(27) }
            if let temperature = marine.seaSurfaceTemperature {
                Text(String(localized: "Sea Temp") + " " + temperature.degrees(settings.temperatureUnit)).tvType(26)
            }
            Spacer()
            DataFreshnessLabel(updatedAt: marine.updatedAt, fetchedAt: marine.fetchedAt, clock: clock)
                .tvType(22).foregroundStyle(.white.opacity(0.73))
            DisclosureMark()
        }
        .singleLine()
        .accessibilityElement(children: .combine)
    }
}

struct MarineDetail: View {
    @Environment(AppState.self) private var appState
    @FocusState private var focused: Date?
    @State private var choice: Date?

    var body: some View {
        DetailPage(title: String(localized: "Marine"), subtitle: appState.snapshot?.location.name) {
            if let snapshot = appState.snapshot, let marine = snapshot.marine {
                let clock = appState.settings.clock(for: snapshot)
                let points = marine.waveTimeline
                let selected = points.first { $0.time == (focused ?? choice) }
                let point = selected ?? marine.observation
                VStack(alignment: .leading, spacing: 32) {
                    readings(point, clock: clock)
                    Rule()
                    HStack {
                        Text("24-Hour Wave Height").tvType(30, .medium)
                        Spacer()
                        DataFreshnessLabel(updatedAt: marine.updatedAt, fetchedAt: marine.fetchedAt, clock: clock)
                            .tvType(22).foregroundStyle(.white.opacity(0.78))
                    }
                    if points.count > 1 {
                        trend(points, clock: clock)
                    } else {
                        Text("No hourly data is available").tvType(27)
                    }
                }
                .padding(.vertical, 22)
            } else {
                Text("Marine data is unavailable.").tvType(32)
            }
        }
        .onChange(of: focused) { _, date in if let date { choice = date } }
    }

    private func readings(_ point: MarineForecastPoint, clock: WeatherClock) -> some View {
        let units = appState.settings.measurementSystem
        let unit = appState.settings.temperatureUnit
        return HStack(spacing: 64) {
            VStack(alignment: .leading, spacing: 14) {
                Text(clock.time(point.time)).tvType(33, .medium).monospacedDigit().foregroundStyle(Color.raynIce)
                Text(point.waveHeight.formattedHeight(system: units)).tvType(103, .light).singleLine()
            }
            .frame(width: 420, alignment: .leading)
            VStack(spacing: 39) {
                HStack {
                    MetricTile(symbol: "location.north", title: "Direction",
                               value: point.waveDirection.map { $0.compassDirection + " " + $0.formattedNumber() + "°" } ?? "—")
                    MetricTile(symbol: "timer", title: "Period", value: point.wavePeriod.map { $0.formattedNumber(decimals: 1) + " s" } ?? "—")
                    MetricTile(symbol: "thermometer.medium", title: "Sea Temp",
                               value: point.seaSurfaceTemperature?.degrees(unit) ?? "—")
                }
                HStack {
                    MetricTile(symbol: "wind", title: "Wind Waves", value: point.windWaveHeight?.formattedHeight(system: units) ?? "—")
                    MetricTile(symbol: "water.waves", title: "Swell", value: point.swellWaveHeight?.formattedHeight(system: units) ?? "—")
                    MetricTile(symbol: "arrow.right", title: "Current", value: current(point, units))
                }
            }
        }
        .padding(.vertical, 28)
        .accessibilityElement(children: .combine)
    }

    private func current(_ point: MarineForecastPoint, _ units: MeasurementSystem) -> String {
        guard let velocity = point.oceanCurrentVelocity else { return "—" }
        let speed = units == .metric ? velocity.formattedNumber(decimals: 1) + " km/h"
            : (velocity * 0.621371).formattedNumber(decimals: 1) + " mph"
        return [point.oceanCurrentDirection?.compassDirection, speed].compactMap { $0 }.joined(separator: " ")
    }

    private func trend(_ points: [MarineForecastPoint], clock: WeatherClock) -> some View {
        let scale = PlotScale(points.map(\.waveHeight), minimumSpan: 0.5, includeZero: true)
        return GeometryReader { geo in
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(Array(points.enumerated()), id: \.element.id) { index, point in
                    Button { choice = point.time } label: {
                        VStack(spacing: 18) {
                            Spacer(minLength: 0)
                            let active = point.time == (focused ?? choice ?? points.first?.time)
                            Capsule().fill(Color.raynIce.opacity(active ? 1 : 0.64))
                                .frame(width: 22, height: max(3, geo.size.height * 0.68 * scale.fraction(point.waveHeight)))
                            Text(clock.time(point.time)).tvType(21).singleLine(0.6).monospacedDigit()
                                .opacity(index.isMultiple(of: 3) ? 1 : 0)
                        }
                        .padding(.vertical, 18)
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(FocusButtonStyle(inset: 1))
                    .focused($focused, equals: point.time)
                    .accessibilityLabel(Text(clock.spokenTime(point.time)))
                    .accessibilityValue(Text(point.waveHeight.formattedHeight(system: appState.settings.measurementSystem)))
                }
            }
            .focusSection()
        }
    }
}
