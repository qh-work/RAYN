import SwiftUI

struct HomeMetrics: View {
    let snapshot: WeatherSnapshot
    let far: Bool
    let gap: CGFloat
    let openConditions: () -> Void
    @Environment(AppState.self) private var appState

    var body: some View {
        GeometryReader { geometry in
            let width = (geometry.size.width - (far ? gap : gap * 2)) / (far ? 2 : 2.86)
            HStack(spacing: gap) {
                air.frame(width: width)
                wind.frame(width: width)
                if !far { humidity }
            }
        }
    }

    private var air: some View {
        let reading = snapshot.airQuality
        let loading = appState.weather.isRefreshing(.airQuality)
        let missing = loading ? String(localized: "Updating…") : String(localized: "No reading")
        let index = String(localized: "European AQI")
        let value = reading.map { index + " " + $0.europeanAQI.formattedNumber() + ", " + $0.level } ?? missing
        return HomeMetric(symbol: "aqi.medium", title: String(localized: "Air Quality"),
                          caption: reading == nil ? missing : index, value: value, identifier: "air-summary",
                          action: { appState.select(scene: .airQuality) }) {
            if let reading {
                let aqi = reading.europeanAQI
                let colors = (0..<6).map { Color(hex: AirQualitySnapshot.colorCode(for: Double($0 * 20 + 10))) }
                VStack(alignment: .leading, spacing: 6) {
                    HomeNumber(number: aqi.formattedNumber(), note: reading.level)
                    // The last European AQI band is open-ended, as on the air page.
                    WeatherRangeBar(start: 0, end: 1, marker: aqi <= 100 ? max(0, aqi / 120) : 11.0 / 12, colors: colors)
                }
            } else {
                Text(verbatim: loading ? "…" : "—").tvType(52)
            }
        }
    }

    private var wind: some View {
        let current = snapshot.current
        let system = appState.settings.measurementSystem
        let speed = current.windSpeed.formattedSpeed(system: system)
        let gusts = String(localized: "Wind Gusts") + " " + current.windGust.formattedSpeed(system: system)
        let direction = current.windDirection.compassDirection
        let value = [speed, String(localized: "Wind Direction") + " " + direction, gusts].joined(separator: ", ")
        return HomeMetric(symbol: "wind", title: String(localized: "Wind Speed"),
                          caption: direction + " · " + gusts, value: value, identifier: "wind-summary",
                          action: openConditions) {
            HStack(spacing: 8) {
                if let separator = speed.lastIndex(of: " ") {
                    HomeNumber(number: String(speed[..<separator]), note: String(speed[speed.index(after: separator)...]))
                } else {
                    Text(speed).tvType(43).singleLine()
                }
                Spacer(minLength: 0)
                if current.windDirection.isFinite {
                    HomeWindDial(direction: current.windDirection).frame(width: 82, height: 82)
                }
            }
        }
    }

    private var humidity: some View {
        let current = snapshot.current
        let dew = String(localized: "Dew Point") + " " + current.dewPoint.degrees(appState.settings.temperatureUnit)
        return HomeMetric(symbol: "drop", title: String(localized: "Humidity"),
                          caption: dew, value: current.relativeHumidity.percent + ", " + dew,
                          identifier: "humidity-summary", action: openConditions) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(current.relativeHumidity.formattedNumber()).tvType(54)
                Text(verbatim: "%").tvType(40)
            }
            .singleLine()
        }
    }
}

private struct HomeMetric<Reading: View>: View {
    let symbol: String
    let title: String
    let caption: String
    let value: String
    let identifier: String
    let action: () -> Void
    @ViewBuilder var reading: Reading

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                HomeHeading(symbol: symbol, title: title, inset: 0).frame(height: 60)
                reading.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                Text(caption).tvType(23).lineLimit(2).minimumScaleFactor(0.77)
                    .multilineTextAlignment(.leading)
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(height: 45, alignment: .bottomLeading)
            }
            .padding(.horizontal, 26)
            .padding(.bottom, 18)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(HomePanel())
        }
        .buttonStyle(FocusButtonStyle(radius: 31, inset: 0))
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(value))
        .accessibilityIdentifier(identifier)
    }
}

private struct HomeNumber: View {
    let number: String
    let note: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(number).tvType(number.count > 3 ? 46 : 54).singleLine().layoutPriority(1)
            Text(note).tvType(25, .medium).foregroundStyle(.white.opacity(0.92))
                .lineLimit(2).minimumScaleFactor(0.67)
                .multilineTextAlignment(.leading)
                .alignmentGuide(.firstTextBaseline) { $0[.lastTextBaseline] }
        }
    }
}

/// Wind bearings describe where air comes from. North is up. A north wind
/// therefore has its source at the top and the arrow points south.
private struct HomeWindDial: View {
    let direction: Double

    var body: some View {
        Canvas { context, size in
            let radius = min(size.width, size.height) / 2
            context.translateBy(x: size.width / 2, y: size.height / 2)
            for index in 0..<32 {
                let cardinal = index.isMultiple(of: 8)
                var tick = Path()
                tick.move(to: CGPoint(x: 0, y: 2 - radius))
                tick.addLine(to: CGPoint(x: 0, y: (cardinal ? 9 : 5) - radius))
                context.stroke(tick, with: .color(.white.opacity(cardinal ? 0.94 : 0.5)), lineWidth: 2)
                context.rotate(by: .degrees(11.25))
            }
            context.rotate(by: .degrees(direction))
            let reach = radius - 12
            context.fill(Path(ellipseIn: CGRect(x: -3.5, y: -reach - 3.5, width: 7, height: 7)), with: .color(.white))
            var shaft = Path()
            shaft.move(to: CGPoint(x: 0, y: -reach))
            shaft.addLine(to: CGPoint(x: 0, y: reach - 10))
            context.stroke(shaft, with: .color(.white), lineWidth: 2.5)
            var tip = Path()
            tip.move(to: CGPoint(x: 0, y: reach + 3))
            tip.addLine(to: CGPoint(x: -8, y: reach - 17))
            tip.addLine(to: CGPoint(x: 0, y: reach - 13))
            tip.addLine(to: CGPoint(x: 8, y: reach - 17))
            tip.closeSubpath()
            context.fill(tip, with: .color(.white))
        }
        .accessibilityHidden(true)
    }
}
