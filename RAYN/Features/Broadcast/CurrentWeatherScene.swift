import SwiftUI

/// The current reading, hour strip and metrics form three focus lanes.
/// The daily list stays in view beside all three, with no scrolling.
struct CurrentWeatherScene: View {
    let snapshot: WeatherSnapshot
    let openHour: (Date?) -> Void
    @Environment(AppState.self) private var appState
    @State private var showsConditions = false
    @State private var showsAlerts = false

    var body: some View {
        GeometryReader { geometry in
            TimelineView(.everyMinute) { timeline in
                home(at: timeline.date, size: geometry.size)
            }
        }
        .fullScreenCover(isPresented: $showsConditions) {
            ConditionsDetail().pausesRotation(.conditions)
        }
        .fullScreenCover(isPresented: $showsAlerts) {
            OfficialAlertsView().pausesRotation(.alerts)
        }
    }

    private func home(at now: Date, size: CGSize) -> some View {
        let settings = appState.settings
        let far = settings.viewingDistance == .far
        let clock = settings.clock(for: snapshot)
        let days = snapshot.days(from: now, limit: far ? 7 : 10)
        let preview = HomeForecast(snapshot: snapshot, at: now, clock: clock,
                                   limit: far || clock.format == .twelveHour ? 7 : 9)
        let today = days.first { clock.calendar.isDate($0.date, inSameDayAs: now) }
        let observedToday = clock.calendar.isDate(snapshot.updatedAt, inSameDayAs: now)
        let gap = size.width * 0.014

        return HStack(spacing: gap) {
            VStack(spacing: gap) {
                Button { showsConditions = true } label: {
                    HomeTemperature(current: snapshot.current, today: today, unit: settings.temperatureUnit)
                        .padding(.horizontal, 24)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .buttonStyle(FocusButtonStyle(radius: 31, inset: 0))
                .accessibilityHint("Press Select to view detailed weather")
                .accessibilityIdentifier("current-details")
                .focusSection()

                HomeHours(snapshot: snapshot, preview: preview, clock: clock, now: now,
                          openHour: openHour, openConditions: { showsConditions = true },
                          openAlerts: { showsAlerts = true })
                    .frame(height: size.height * 0.35)
                    .focusSection()

                HomeMetrics(snapshot: snapshot, far: far, gap: gap) { showsConditions = true }
                    .frame(height: size.height * 0.266)
                    .focusSection()
            }
            .frame(width: size.width * 0.6025)

            HomeDays(days: days, clock: clock, now: now,
                     current: observedToday ? snapshot.current.temperature : nil,
                     sunlight: sunlight(at: now))
                .focusSection()
        }
        .frame(width: size.width, height: size.height)
    }

    private func sunlight(at date: Date) -> Double {
        let sun = SolarPositionCalculator.solarPosition(at: date, location: snapshot.location)
        return SkyLight(elevation: sun.elevation, theme: snapshot.theme, cloudCover: snapshot.current.cloudCover,
                        azimuth: sun.azimuth, visibility: snapshot.current.visibility).disc
    }
}

private struct HomeTemperature: View {
    let current: CurrentConditions
    let today: DailyForecastPoint?
    let unit: TemperatureUnit

    var body: some View {
        let condition = WeatherCodeMapper.description(for: current.weatherCode, isDay: current.isDay,
                                                      visibility: current.visibility)
        let feels = String(localized: "Feels Like") + " " + current.feelsLike.degrees(unit)
        let range = today?.highLowDescription(in: unit)
        let size: CGFloat = switch current.temperature.formattedTemperature(unit: unit).count {
        case ...2: 180
        case 3: 156
        default: 130
        }
        HStack(spacing: 40) {
            WeatherSymbol(code: current.weatherCode, isDay: current.isDay, size: 114, visibility: current.visibility)
            TemperatureText(value: current.temperature, unit: unit, fontSize: size).fixedSize()
            VStack(alignment: .leading, spacing: 15) {
                // A long weather description keeps its own line before
                // reducing type. The high and low always remain together.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 20) {
                        Text(condition).tvType(45, .medium)
                        Text(feels).tvType(29).foregroundStyle(.white.opacity(0.86))
                    }
                    .fixedSize()
                    VStack(alignment: .leading, spacing: 8) {
                        Text(condition).tvType(41, .medium).lineLimit(2).minimumScaleFactor(0.72)
                        Text(feels).tvType(29).singleLine().foregroundStyle(.white.opacity(0.86))
                    }
                }
                if let range { Text(range).tvType(30, .medium).singleLine() }
            }
            .multilineTextAlignment(.leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(condition))
        .accessibilityValue(Text([current.temperature.degrees(unit), feels, range].compactMap { $0 }.joined(separator: ", ")))
    }
}

extension DailyForecastPoint {
    func highLowDescription(in unit: TemperatureUnit) -> String {
        L10n.format("High %@°  ·  Low %@°", high.formattedTemperature(unit: unit), low.formattedTemperature(unit: unit))
    }
}

struct HomeHeading: View {
    let symbol: String
    let title: String
    var disclosure = true
    var warning = false
    // Forecast rows draw their own focus stroke. Metric cards focus as a unit.
    var inset: CGFloat = 10

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).tvType(25).accessibilityHidden(true)
            Text(title).tvType(25, warning ? .semibold : .medium)
                .lineLimit(warning ? 2 : 1).minimumScaleFactor(0.72)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if disclosure { DisclosureMark() }
        }
        .foregroundStyle(warning ? Color.raynGold : Color.white.opacity(0.9))
        .padding(.horizontal, inset)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
    }
}

struct HomePanel: View {
    var sunlight: Double = 0
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let strong = contrast == .increased
        let opacity = opaque ? 1.0 : strong ? 0.87 : 0.58
        let shape = RoundedRectangle(cornerRadius: 31, style: .continuous)
        // The simulated sun crosses the first few forecast rows. Protect
        // those readings in direct sun, keeping the same tint after dark.
        let top = min(1, opacity + 0.31 * sunlight)
        let fill = LinearGradient(stops: [
            .init(color: Color(hex: 0x21496D).opacity(top), location: 0),
            .init(color: Color(hex: 0x1E4467).opacity(min(1, top + 0.02)), location: 0.27),
            .init(color: Color(hex: 0x1B3F61).opacity(min(1, opacity + 0.05)), location: 0.58),
            .init(color: Color(hex: 0x163758).opacity(min(1, opacity + 0.08)), location: 1)
        ], startPoint: .top, endPoint: .bottom)
        shape
            .fill(fill)
            .overlay(shape.strokeBorder(.white.opacity(strong ? 0.4 : 0.09), lineWidth: 1))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
