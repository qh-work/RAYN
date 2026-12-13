import SwiftUI

/// Ten permanent focus targets keep the entire forecast visible on a TV.
/// Focus previews the day on the right. Select opens the full detail.
struct DailyForecastScene: View {
    let snapshot: WeatherSnapshot
    @Environment(AppState.self) private var appState
    @FocusState private var focusedDay: Date?
    @State private var selection: Date?
    @State private var showingDetails = false

    var body: some View {
        TimelineView(.everyMinute) { timeline in
            let days = snapshot.days(from: timeline.date)
            let scale = PlotScale(days.flatMap { [$0.low, $0.high] }, minimumSpan: 4)
            let clock = appState.settings.clock(for: snapshot)
            let selected = days.first { $0.date == selection } ?? days.first
            GeometryReader { geometry in
                HStack(spacing: geometry.size.width * 0.04) {
                    VStack(spacing: 0) {
                        ForEach(days) { point in
                            let active = point.date == selected?.date
                            let isToday = clock.calendar.isDate(point.date, inSameDayAs: timeline.date)
                                && clock.calendar.isDate(snapshot.updatedAt, inSameDayAs: timeline.date)
                            Button {
                                selection = point.date
                                showingDetails = true
                            } label: {
                                ForecastRow(point: point, title: clock.dayLabel(point.date, relativeTo: timeline.date),
                                            clock: clock, unit: appState.settings.temperatureUnit, range: scale,
                                            current: isToday ? snapshot.current.temperature : nil)
                                    .background {
                                        if active {
                                            RoundedRectangle(cornerRadius: 15, style: .continuous)
                                                .fill(.white.opacity(0.09))
                                        }
                                    }
                            }
                            .buttonStyle(FocusButtonStyle(radius: 15, inset: 0))
                            .focused($focusedDay, equals: point.date)
                            .accessibilityIdentifier("day-row")
                            .accessibilityAddTraits(active ? .isSelected : [])
                        }
                    }
                    .frame(width: geometry.size.width * 0.565)
                    .focusSection()
                    .defaultFocus($focusedDay, selected?.date, priority: .userInitiated)
                    Rule(vertical: true)
                    if let selected {
                        DayOverview(point: selected, clock: clock)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                    }
                }
                .padding(.vertical, 42)
            }
        }
        .onChange(of: focusedDay) { _, date in
            if let date {
                selection = date
                appState.noteFocusInteraction()
            }
        }
        .fullScreenCover(isPresented: $showingDetails, onDismiss: {
            focusedDay = selection
        }) {
            DayDetail(selection: $selection)
                .pausesRotation(.dailyDetail)
        }
    }
}

private struct ForecastRow: View {
    let point: DailyForecastPoint
    let title: String
    let clock: WeatherClock
    let unit: TemperatureUnit
    let range: PlotScale
    let current: Double?

    var body: some View {
        HStack(spacing: 18) {
            Text(title).tvType(27, .medium).frame(width: 164, alignment: .leading)
            Text(point.date.formatted(.monthDay, timezoneIdentifier: clock.timezoneIdentifier))
                .tvType(22).foregroundStyle(.white.opacity(0.72)).frame(width: 104, alignment: .leading)
            WeatherSymbol(code: point.weatherCode, isDay: true, size: 40)
            Text(point.precipitationProbability.percent)
                .tvType(23, .medium).foregroundStyle(Color.raynIce).frame(width: 78, alignment: .trailing)
                .opacity(point.precipitationProbability >= 20 ? 1 : 0)
            Text(point.low.degrees(unit)).foregroundStyle(.white.opacity(0.78)).frame(width: 90, alignment: .trailing)
            WeatherRangeBar(day: point, range: range, current: current)
            Text(point.high.degrees(unit)).frame(width: 90, alignment: .leading)
            DisclosureMark()
        }
        .singleLine(0.64)
        .tvType(30, .medium)
        .monospacedDigit()
        .padding(.horizontal, 22)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title + "  " + WeatherCodeMapper.description(for: point.weatherCode, isDay: true)))
        .accessibilityValue(Text(accessibleRange))
        .accessibilityHint("Press Select to view detailed weather")
    }

    private var accessibleRange: String {
        L10n.format("High %@°  ·  Low %@°", point.high.formattedTemperature(unit: unit),
                    point.low.formattedTemperature(unit: unit)) + "  " + String(localized: "Precipitation Chance") +
        " " + point.precipitationProbability.percent
    }
}

private struct DayOverview: View {
    let point: DailyForecastPoint
    let clock: WeatherClock
    @Environment(AppState.self) private var appState

    var body: some View {
        let settings = appState.settings
        VStack(alignment: .leading, spacing: 28) {
            Text(clock.dateLabel(point.date)).tvType(35, .medium).singleLine()
            HStack(spacing: 26) {
                WeatherSymbol(code: point.weatherCode, isDay: true, size: 82)
                Text(WeatherCodeMapper.description(for: point.weatherCode, isDay: true))
                    .tvType(44, .medium).singleLine(0.58)
            }
            HStack(alignment: .firstTextBaseline, spacing: 20) {
                TemperatureText(value: point.high, unit: settings.temperatureUnit, fontSize: 122)
                Text(point.low.degrees(settings.temperatureUnit))
                    .tvType(74, .light).foregroundStyle(.white.opacity(0.65)).singleLine()
            }
            Rule()
            HStack {
                MetricTile(symbol: "drop", title: "Precipitation Chance", value: point.precipitationProbability.percent, accent: .raynIce)
                MetricTile(symbol: "wind", title: "Max Wind", value: point.windSpeed.formattedSpeed(system: settings.measurementSystem))
            }
            HStack {
                MetricTile(symbol: "sunrise", title: "Sunrise", value: clock.time(point.sunrise), accent: .raynGold)
                MetricTile(symbol: "sunset", title: "Sunset", value: clock.time(point.sunset), accent: .raynGold)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("daily-preview")
    }
}

struct DayDetail: View {
    @Binding var selection: Date?
    @Environment(AppState.self) private var appState
    @State private var hourlyDate: Date?
    @State private var returningFromHours = false
    @FocusState private var hoursFocused: Bool

    var body: some View {
        // Retain the existing daily-detail presentation and its rotation
        // suspension while moving between the two levels of detail.
        ZStack {
            if let hourlyDate, let snapshot = appState.snapshot {
                DayHoursView(snapshot: snapshot, date: hourlyDate) {
                    let days = snapshot.days(from: .now)
                    selection = days.first(where: { $0.date == hourlyDate })?.date ?? days.first?.date
                    returningFromHours = selection == hourlyDate
                    self.hourlyDate = nil
                }
            } else {
                overview
            }
        }
    }

    private var overview: some View {
        DetailPage(title: String(localized: "10-Day Forecast"), subtitle: appState.snapshot?.location.name) {
            if let snapshot = appState.snapshot {
                let days = snapshot.days(from: .now)
                let index = days.firstIndex { $0.date == selection } ?? 0
                if days.indices.contains(index) {
                    let point = days[index]
                    let settings = appState.settings
                    let clock = settings.clock(for: snapshot)
                    let canInspect = appState.visibleScenes.contains(.hourly)
                        && !DayHourSeries(date: point.date, hours: point.hours, clock: clock).points.isEmpty
                    VStack(spacing: 30) {
                        HStack(spacing: 66) {
                            DayOverview(point: point, clock: clock).frame(maxWidth: 600)
                            Rule(vertical: true)
                            VStack(spacing: 36) {
                                HStack {
                                    MetricTile(symbol: "cloud.rain", title: "Expected Precipitation",
                                               value: point.precipitation.formattedPrecipitation(system: settings.measurementSystem),
                                               accent: .raynIce)
                                    MetricTile(symbol: "wind", title: "Wind Gusts",
                                               value: point.windGust.formattedSpeed(system: settings.measurementSystem))
                                }
                                HStack {
                                    MetricTile(symbol: "sun.max", title: "UV Index",
                                               value: point.uvIndex?.formattedNumber(decimals: 1) ?? "—", accent: .raynGold)
                                    MetricTile(symbol: "clock", title: "Daylight", value: DaylightInterval.label(point.daylight))
                                }
                                Rule()
                                HStack(spacing: 26) {
                                    MoonDisk(moon: lunarPhase(point, clock)).frame(width: 100, height: 100)
                                    Text(lunarPhase(point, clock).title).tvType(35, .medium).singleLine()
                                    Spacer()
                                }
                            }
                        }
                        .frame(maxHeight: .infinity)
                        .padding(.vertical, 18)
                        Rule()
                        HStack(spacing: 34) {
                            Button { if index > 0 { selection = days[index - 1].date } } label: {
                                ActionLabel(title: String(localized: "Previous Day"), symbol: "arrow.left")
                            }
                            .disabled(index == 0)
                            .accessibilityIdentifier("day-previous")
                            Text(verbatim: "\(index + 1) / \(days.count)").tvType(25).monospacedDigit()
                            Button { if index + 1 < days.count { selection = days[index + 1].date } } label: {
                                ActionLabel(title: String(localized: "Next Day"), symbol: "arrow.right")
                            }
                            .disabled(index + 1 >= days.count)
                            .accessibilityIdentifier("day-next")
                            if canInspect {
                                Button { hourlyDate = point.date } label: {
                                    ActionLabel(title: String(localized: "Hourly Forecast"), symbol: "clock")
                                }
                                .focused($hoursFocused)
                                .accessibilityIdentifier("day-hours")
                            }
                        }
                        .buttonStyle(FocusButtonStyle(radius: 32, inset: 0, filled: true))
                        .frame(maxWidth: .infinity)
                        .focusSection()
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("day-detail")
                    .task {
                        guard returningFromHours else { return }
                        returningFromHours = false
                        await Task.yield()
                        if canInspect && !Task.isCancelled { hoursFocused = true }
                    }
                }
            }
        }
    }

    private func lunarPhase(_ point: DailyForecastPoint, _ clock: WeatherClock) -> MoonPhaseInfo {
        let noon = clock.calendar.date(bySettingHour: 12, minute: 0, second: 0, of: point.date)
        return MoonPhaseCalculator.info(at: noon ?? point.date)
    }
}
