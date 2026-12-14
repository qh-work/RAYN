import SwiftUI

/// Only measured forecast points receive focus. A missing sample occupies its
/// normal position on the axis without introducing any synthetic weather data.
struct DayHourSeries {
    let columns: [HourlyPlotColumn]
    let points: [HourlyForecastPoint]

    init(date: Date, hours: [HourlyForecastPoint]?, clock: WeatherClock) {
        guard let interval = clock.calendar.dateInterval(of: .day, for: date) else {
            columns = []
            points = []
            return
        }
        var seen = Set<Date>()
        let samples = (hours ?? []).filter { point in
            point.time >= interval.start && point.time < interval.end && point.temperature.isFinite
                && point.apparentTemperature?.isFinite != false && (0...100).contains(point.precipitationProbability)
                && point.precipitation.isFinite && point.windSpeed.isFinite && seen.insert(point.time).inserted
        }.sorted { $0.time < $1.time }
        points = samples
        guard let first = samples.first else {
            columns = []
            return
        }

        // Use elapsed hours rather than the clock's hour field. During a
        // fall-back both 01:00 readings are real, with different UTC offsets.
        // Some providers use UTC hours even in :30 and :45 time zones.
        let hour: TimeInterval = 3_600
        let phase = first.time.timeIntervalSince(interval.start).truncatingRemainder(dividingBy: hour)
        var slots: [HourlyPlotColumn] = []
        var index = 0
        var start = interval.start
        while start < interval.end {
            let end = start.addingTimeInterval(hour)
            let before = index
            while index < samples.count && samples[index].time < end {
                slots.append(HourlyPlotColumn(samples[index]))
                index += 1
            }
            let tick = start.addingTimeInterval(phase)
            if index == before && tick < interval.end { slots.append(HourlyPlotColumn(gapAt: tick)) }
            start = end
        }
        columns = slots
    }

    func nearest(to time: Date) -> HourlyForecastPoint? {
        points.min { abs($0.time.timeIntervalSince(time)) < abs($1.time.timeIntervalSince(time)) }
    }
}

struct DayHoursView: View {
    let snapshot: WeatherSnapshot
    let date: Date
    let goBack: () -> Void
    @Environment(AppState.self) private var appState
    @FocusState private var focusedHour: Date?
    @State private var selection: Date?

    var body: some View {
        let settings = appState.settings
        let clock = settings.clock(for: snapshot)
        let day = snapshot.daily.first { clock.calendar.isDate($0.date, inSameDayAs: date) }
        let series = DayHourSeries(date: date, hours: day?.hours, clock: clock)
        GeometryReader { geometry in
            VStack(alignment: .leading, spacing: 26) {
                HStack(spacing: 28) {
                    Text(clock.dateLabel(date)).tvType(46, .semibold).singleLine()
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("day-hours-date")
                    Text(snapshot.location.name).tvType(28).singleLine().foregroundStyle(.white.opacity(0.76))
                    Spacer(minLength: 12)
                    Button(action: goBack) {
                        ActionLabel(title: String(localized: "Back"), symbol: "chevron.backward")
                    }
                    .buttonStyle(FocusButtonStyle(radius: 32, inset: 0, filled: true))
                    .layoutPriority(1)
                    .accessibilityIdentifier("day-hours-back")
                }
                .focusSection()
                Rule()
                if let selected = series.nearest(to: focusedHour ?? selection ?? initialHour(clock)) {
                    HourReadout(point: selected, clock: clock)
                        .frame(height: geometry.size.height * 0.18)
                    Rule()
                    HourlyLegend()
                    HourlyPlot(columns: series.columns, selected: selected.time, settings: settings,
                               clock: clock, focus: $focusedHour, pointIdentifier: "day-hour-point") { date in
                        selection = date
                        appState.noteFocusInteraction()
                    }
                    .defaultFocus($focusedHour, selected.time, priority: .userInitiated)
                    .task(id: date) {
                        selection = selected.time
                        await Task.yield()
                        if !Task.isCancelled { focusedHour = selected.time }
                    }
                    if series.columns.count > series.points.count {
                        Text("Missing hours appear as gaps.").tvType(21).singleLine()
                            .foregroundStyle(.white.opacity(0.83))
                    }
                } else {
                    // A refresh while this page is open may remove the day.
                    Text("No hourly data is available").tvType(32).singleLine()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .padding(.horizontal, geometry.size.width * 0.054)
            .padding(.vertical, geometry.size.height * 0.058)
            .environment(\.raynLayoutScale, RAYNLayout.scale(for: geometry.size, viewingDistance: settings.viewingDistance))
        }
        .ignoresSafeArea()
        .foregroundStyle(.white)
        .background(Color(hex: 0x0C1B2C).ignoresSafeArea())
        .preferredColorScheme(.dark)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("day-hours-detail")
        .onChange(of: focusedHour) { _, time in
            guard let time else { return }
            selection = time
            appState.noteFocusInteraction()
        }
        .onExitCommand { goBack() }
    }

    private func initialHour(_ clock: WeatherClock) -> Date {
        let now = Date.now
        if clock.calendar.isDate(date, inSameDayAs: now) { return now }
        return clock.calendar.date(bySettingHour: 12, minute: 0, second: 0, of: date) ?? date
    }
}
