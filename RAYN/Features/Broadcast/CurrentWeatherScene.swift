import SwiftUI

struct CurrentWeatherScene: View {
    let snapshot: WeatherSnapshot
    let openHour: (Date?) -> Void
    @Environment(AppState.self) private var appState
    @State private var showsConditions = false
    @State private var showsAlerts = false

    var body: some View {
        GeometryReader { geometry in
            TimelineView(.everyMinute) { timeline in
                home(at: max(timeline.date, Date()), layout: HomeLayout(size: geometry.size))
            }
        }
        .fullScreenCover(isPresented: $showsConditions) {
            ConditionsDetail().pausesRotation(.conditions)
        }
        .fullScreenCover(isPresented: $showsAlerts) {
            OfficialAlertsView().pausesRotation(.alerts)
        }
    }

    private func home(at now: Date, layout: HomeLayout) -> some View {
        let settings = appState.settings
        let far = settings.viewingDistance == .far
        let clock = settings.clock(for: snapshot)
        let days = snapshot.days(from: now, limit: far ? 5 : 6)
        let today = days.first { clock.calendar.isDate($0.date, inSameDayAs: now) }
        let observedToday = clock.calendar.isDate(snapshot.updatedAt, inSameDayAs: now)
        let slots = layout.hourCount(distance: settings.viewingDistance, format: clock.format)
        let preview = HomeForecast(snapshot: snapshot, at: now, clock: clock, limit: slots)
        let openDetails: () -> Void = { showsConditions = true }

        return VStack(spacing: 0) {
            HomeTemperature(snapshot: snapshot, today: today, unit: settings.temperatureUnit,
                            far: far, advice: snapshot.clothingAdvice(at: now), openConditions: openDetails)
                .frame(width: layout.size.width, height: layout.sky)

            HStack(spacing: layout.gap) {
                VStack(spacing: layout.gap) {
                    HomeHours(snapshot: snapshot, preview: preview, clock: clock, now: now,
                              openHour: openHour, openConditions: openDetails,
                              openAlerts: { showsAlerts = true })
                        .frame(width: layout.pair * 2 + layout.gap, height: layout.hourly)
                        .focusSection()

                    HStack(spacing: layout.gap) {
                        HomeDays(days: days, clock: clock, now: now,
                                 current: observedToday ? snapshot.current.temperature : nil)
                            .frame(width: layout.pair, height: layout.air + layout.gap + layout.metric)
                            .focusSection()

                        VStack(spacing: layout.gap) {
                            HomeAirQuality(snapshot: snapshot)
                                .frame(width: layout.pair, height: layout.air)
                                .focusSection()
                            HStack(spacing: layout.gap) {
                                HomeUV(current: snapshot.current, today: today, openConditions: openDetails)
                                    .frame(width: layout.single)
                                HomeSolar(today: today, clock: clock, now: now)
                                    .frame(width: layout.single)
                            }
                            .frame(height: layout.metric)
                            .focusSection()
                        }
                    }
                }

                VStack(spacing: layout.gap) {
                    HomeWeatherMap(snapshot: snapshot)
                        .frame(width: layout.pair, height: layout.hourly + layout.gap + layout.air)
                        .focusSection()

                    HStack(spacing: layout.gap) {
                        HomeWind(current: snapshot.current, system: settings.measurementSystem, openConditions: openDetails)
                            .frame(width: layout.single)
                        HomeHumidity(current: snapshot.current, unit: settings.temperatureUnit, openConditions: openDetails)
                            .frame(width: layout.single)
                    }
                    .frame(height: layout.metric)
                    .focusSection()
                }
            }
        }
        .frame(width: layout.size.width, height: layout.size.height)
    }
}

/// The forecast spans four columns and the map spans two rows. Reserve the
/// top third of the screen for the reading, including the overlaid toolbar.
private struct HomeLayout {
    let size: CGSize

    var sky: CGFloat { size.height / 3 }
    var gap: CGFloat { size.width * 0.0105 }
    var pair: CGFloat { (size.width - 2 * gap) / 3 }
    var single: CGFloat { (pair - gap) / 2 }
    private var rows: CGFloat { size.height - sky - 2 * gap }
    var hourly: CGFloat { rows * 0.34 }
    var air: CGFloat { rows * 0.31 }
    var metric: CGFloat { rows - hourly - air }

    func hourCount(distance: ViewingDistance, format: ClockFormat) -> Int {
        if format == .twelveHour { return distance == .far ? 8 : 10 }
        switch distance {
        case .near: return 12
        case .standard: return 11
        case .far: return 9
        }
    }
}

private struct HomeTemperature: View {
    let snapshot: WeatherSnapshot
    let today: DailyForecastPoint?
    let unit: TemperatureUnit
    let far: Bool
    let advice: ClothingAdvice
    let openConditions: () -> Void
    @Environment(\.raynLayoutScale) private var scale
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let current = snapshot.current
        let condition = WeatherCodeMapper.description(for: current.weatherCode, isDay: current.isDay,
                                                      visibility: current.visibility)
        let range = today?.highLowDescription(in: unit)
        GeometryReader { geometry in
            let height = geometry.size.height
            let width = geometry.size.width * 0.43
            VStack(spacing: 0) {
                Text(snapshot.location.name)
                    .tvType(36, .medium).singleLine(0.58)
                    .frame(width: width, height: height * 0.17)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("home-city-name")

                Button(action: openConditions) {
                    VStack(spacing: 0) {
                        // Balance the raised degree sign against the digits.
                        TemperatureText(value: current.temperature, unit: unit, fontSize: far ? 121 : 133)
                            .fixedSize()
                            .offset(x: 14 * scale)
                            .frame(height: height * 0.46)
                        Text(condition).tvType(26, .medium).singleLine()
                            .frame(height: height * 0.115)
                        HStack(spacing: 14) {
                            if let range {
                                Text(range).singleLine(0.78).layoutPriority(1)
                                Text(verbatim: "·").accessibilityHidden(true)
                            }
                            Label(advice.outfit, systemImage: "tshirt.fill").singleLine(0.66)
                        }
                        .tvType(far ? 22 : 24, .medium)
                        .frame(height: height * 0.11)
                    }
                    .frame(width: width)
                }
                .buttonStyle(FocusButtonStyle(radius: 26, inset: -6))
                .accessibilityLabel(Text(condition))
                .accessibilityValue(Text([current.temperature.degrees(unit), range,
                                          String(localized: "Clothing Index"), advice.outfit].compactMap { $0 }.joined(separator: ", ")))
                .accessibilityHint("Press Select to view detailed weather")
                .accessibilityIdentifier("current-details")
                // From either wing of the toolbar a downward swipe can
                // reach the reading without making the focus ring full width.
                .frame(maxWidth: .infinity)
                .focusSection()
            }
            .padding(.top, height * 0.055)
            .shadow(color: .black.opacity(contrast == .increased ? 0.65 : 0.32), radius: 5, y: 2)
        }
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
    var detail: String?
    var warning = false
    // Forecast rows draw their own focus stroke. Metric cards focus as a unit.
    var inset: CGFloat = 10
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let tint = Color.white.opacity(contrast == .increased || warning ? 1 : 0.90)
        HStack(spacing: 9) {
            Image(systemName: symbol).tvType(20)
                .foregroundStyle(warning ? Color.raynGold : tint)
                .accessibilityHidden(true)
            Text(title)
                .textCase(warning ? nil : .uppercase)
                .tvType(warning ? 22 : 20, warning ? .semibold : .medium)
                .lineLimit(warning ? 2 : 1).minimumScaleFactor(0.68)
                .multilineTextAlignment(.leading)
                .layoutPriority(1)
            Spacer(minLength: 0)
            if let detail {
                Text(detail).tvType(21).singleLine(0.72)
                    .foregroundStyle(.white.opacity(0.94))
            }
        }
        .foregroundStyle(tint)
        .padding(.horizontal, inset)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text([title, detail].compactMap { $0 }.joined(separator: ", ")))
    }
}

struct HomePanel: View {
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let strong = contrast == .increased
        let opacity = opaque ? 1.0 : strong ? 0.9 : 0.58
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        let fill = LinearGradient(colors: [
            Color(hex: 0x0C2B4B).opacity(opacity),
            Color(hex: 0x10304D).opacity(min(1, opacity + 0.04))
        ], startPoint: .top, endPoint: .bottom)
        shape
            .fill(fill)
            .overlay(shape.strokeBorder(.white.opacity(strong ? 0.43 : 0), lineWidth: 1))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
