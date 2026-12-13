import SwiftUI

/// Solar and lunar diagrams live here. The detail views compute golden hours
/// and the multi-day series only when selected.
struct AstronomyScene: View {
    private enum Detail: Int, Identifiable {
        case sun, moon, marine
        var id: Int { rawValue }
    }

    let snapshot: WeatherSnapshot
    @Environment(AppState.self) private var appState
    @State private var detail: Detail?

    var body: some View {
        TimelineView(.everyMinute) { time in
            let now = time.date
            let clock = appState.settings.clock(for: snapshot)
            let days = snapshot.days(from: now)
            let today = days.first
            let phase = MoonPhaseCalculator.info(at: now)
            let sun = SolarPositionCalculator.solarPosition(at: now, location: snapshot.location)
            let sameDay = clock.calendar.isDate(now, inSameDayAs: snapshot.updatedAt)
            GeometryReader { geometry in
                VStack(spacing: 36) {
                    HStack(spacing: 72) {
                        Button { detail = .sun } label: {
                            VStack(alignment: .leading, spacing: 28) {
                                heading(String(localized: "Sun"))
                                SolarDial(sunrise: today?.sunrise, sunset: today?.sunset, daylight: today?.daylight,
                                          now: now, clock: clock)
                                    .frame(height: geometry.size.height * 0.375)
                                Rule()
                                HStack {
                                    MetricTile(symbol: "sun.max", title: "Sun Elevation",
                                               value: sun.elevation.formattedNumber(decimals: 1) + "°", accent: .raynGold)
                                    MetricTile(symbol: "location.north", title: "Sun Azimuth",
                                               value: sun.azimuth.formattedNumber() + "° " + sun.azimuth.compassDirection)
                                }
                            }
                        }
                        .accessibilityIdentifier("sun-details")
                        .accessibilityHint("Press Select to view the solar path and daylight details")

                        Rule(vertical: true).frame(height: geometry.size.height * 0.60)

                        Button { detail = .moon } label: {
                            VStack(alignment: .leading, spacing: 28) {
                                heading(String(localized: "Moon Phase"))
                                LunarDial(moon: phase,
                                          moonrise: today?.moonrise ?? (sameDay ? snapshot.current.moonrise : nil),
                                          moonset: today?.moonset ?? (sameDay ? snapshot.current.moonset : nil),
                                          clock: clock)
                                    .frame(height: geometry.size.height * 0.375)
                                Rule()
                                HStack {
                                    MetricTile(symbol: "moon", title: "Next Major Phase", value: phase.nextPhaseTitle, accent: .raynIce)
                                    MetricTile(symbol: "calendar", title: "Time",
                                               value: phase.nextPhaseDate.formatted(.monthDay, timezoneIdentifier: clock.timezoneIdentifier))
                                }
                            }
                        }
                        .accessibilityIdentifier("moon-details")
                        .accessibilityHint("Press Select to view the lunar calendar")
                    }
                    .buttonStyle(FocusButtonStyle(radius: 24, inset: -22))
                    .frame(maxHeight: .infinity)
                    .focusSection()

                    if let marine = snapshot.marine {
                        Rule()
                        Button { detail = .marine } label: {
                            MarineSummary(marine: marine, clock: clock)
                        }
                        .buttonStyle(FocusButtonStyle(inset: -14))
                        .accessibilityIdentifier("marine-details")
                    } else if appState.weather.failures.contains(.marine) {
                        Button { appState.weather.refresh([.marine], force: true) } label: {
                            ActionLabel(title: String(localized: "Retry") + " · " + String(localized: "Marine"),
                                        symbol: "water.waves")
                        }
                        .buttonStyle(FocusButtonStyle(radius: 32, inset: 0, filled: true))
                        .disabled(appState.weather.isRefreshing(.marine))
                        .accessibilityIdentifier("marine-retry")
                    }
                }
                .padding(.vertical, 44)
            }
        }
        .fullScreenCover(item: $detail) { item in
            Group {
                switch item {
                case .sun: SunDetail()
                case .moon: MoonDetail()
                case .marine: MarineDetail()
                }
            }
            .pausesRotation(.astronomyDetail)
        }
    }

    private func heading(_ title: String) -> some View {
        HStack(spacing: 16) {
            Text(title).tvType(46, .medium)
            DisclosureMark()
        }
    }
}

private struct SunDetail: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        DetailPage(title: String(localized: "Solar path and daylight"), subtitle: appState.snapshot?.location.name) {
            if let snapshot = appState.snapshot {
                TimelineView(.everyMinute) { time in
                    let now = time.date
                    let clock = appState.settings.clock(for: snapshot)
                    let days = snapshot.days(from: now)
                    let today = days.first
                    let position = SolarPositionCalculator.info(at: now, location: snapshot.location)
                    VStack(alignment: .leading, spacing: 27) {
                        HStack(spacing: 88) {
                            SolarDial(sunrise: today?.sunrise, sunset: today?.sunset, daylight: today?.daylight,
                                      now: now, clock: clock)
                            VStack(alignment: .leading, spacing: 26) {
                                HStack {
                                    MetricTile(symbol: "clock", title: "Daylight Remaining",
                                               value: remaining(today, at: now), accent: .raynGold)
                                    MetricTile(symbol: "calendar", title: "Tomorrow’s Change",
                                               value: change(days))
                                }
                                HStack {
                                    MetricTile(symbol: "sun.max", title: "Sun Elevation",
                                               value: position.elevation.formattedNumber(decimals: 1) + "°")
                                    MetricTile(symbol: "location.north", title: "Sun Azimuth",
                                               value: position.azimuth.formattedNumber(decimals: 1) + "°")
                                }
                                HStack {
                                    MetricTile(symbol: "sunrise", title: "Golden Hour",
                                               value: range(position.morningGoldenHourStart, position.morningGoldenHourEnd, clock),
                                               accent: .raynGold)
                                    MetricTile(symbol: "sunset", title: "Golden Hour",
                                               value: range(position.eveningGoldenHourStart, position.eveningGoldenHourEnd, clock),
                                               accent: .raynGold)
                                }
                            }
                        }
                        Rule()
                        Text("10-Day Daylight Trend").tvType(30, .medium)
                        DaylightTrend(days: days, clock: clock).frame(maxHeight: 278)
                    }
                    .padding(.vertical, 15)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("solar-path")
                }
            }
        }
    }

    private func range(_ start: Date?, _ end: Date?, _ clock: WeatherClock) -> String {
        guard let start, let end, end > start else { return "—" }
        return clock.time(start) + " – " + clock.time(end)
    }

    private func remaining(_ point: DailyForecastPoint?, at date: Date) -> String {
        guard let interval = DaylightInterval(sunrise: point?.sunrise, sunset: point?.sunset) else { return "—" }
        return DaylightInterval.label(interval.duration * (1 - interval.progress(at: date)))
    }

    private func change(_ days: [DailyForecastPoint]) -> String {
        guard days.count > 1, let today = days[0].daylight, let tomorrow = days[1].daylight else { return "—" }
        let minutes = Int64(((tomorrow - today) / 60).rounded())
        if minutes == 0 { return String(localized: "No Change") }
        return L10n.format(minutes > 0 ? "%lld min longer" : "%lld min shorter", abs(minutes))
    }
}

private struct DaylightTrend: View {
    let days: [DailyForecastPoint]
    let clock: WeatherClock

    var body: some View {
        GeometryReader { geometry in
            HStack(alignment: .bottom, spacing: 12) {
                ForEach(days) { point in
                    VStack(spacing: 16) {
                        Text(DaylightInterval.label(point.daylight))
                            .tvType(21, .medium).monospacedDigit().singleLine()
                        let height = geometry.size.height * 0.59
                        ZStack(alignment: .bottom) {
                            Capsule().fill(.white.opacity(0.10)).frame(width: 26, height: height)
                            if let duration = point.daylight {
                                Capsule().fill(Color.raynGold)
                                    .frame(width: 26, height: height * min(1, max(0, duration / 86_400)))
                            }
                        }
                        Text(point.date.formatted(.monthDay, timezoneIdentifier: clock.timezoneIdentifier))
                            .tvType(23).singleLine().foregroundStyle(.white.opacity(0.76))
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

private struct MoonDetail: View {
    @Environment(AppState.self) private var appState
    @FocusState private var focus: Date?
    @State private var selection: Date?

    var body: some View {
        DetailPage(title: String(localized: "Moon details"), subtitle: appState.snapshot?.location.name) {
            if let snapshot = appState.snapshot {
                TimelineView(.everyMinute) { time in
                    let clock = appState.settings.clock(for: snapshot)
                    let dates = clock.localNoons(startingAt: time.date, count: 14)
                    let day = dates.first { $0 == (focus ?? selection) } ?? dates.first ?? time.date
                    let instant = clock.calendar.isDate(time.date, inSameDayAs: day) ? time.date : day
                    let moon = MoonPhaseCalculator.info(at: instant)
                    let daily = snapshot.daily.first { clock.calendar.isDate($0.date, inSameDayAs: day) }
                    let isCurrent = clock.calendar.isDate(snapshot.updatedAt, inSameDayAs: day)
                    VStack(alignment: .leading, spacing: 26) {
                        HStack(spacing: 96) {
                            LunarDial(moon: moon, moonrise: daily?.moonrise ?? (isCurrent ? snapshot.current.moonrise : nil),
                                      moonset: daily?.moonset ?? (isCurrent ? snapshot.current.moonset : nil), clock: clock)
                            VStack(alignment: .leading, spacing: 28) {
                                Text(clock.dateLabel(instant)).tvType(43, .medium).singleLine()
                                MetricTile(symbol: "moon", title: "Next Major Phase", value: moon.nextPhaseTitle, accent: .raynIce)
                                Text(moon.nextPhaseDate.formatted(.monthDay, timezoneIdentifier: clock.timezoneIdentifier))
                                    .tvType(28).foregroundStyle(.white.opacity(0.8))
                            }
                        }
                        .frame(maxHeight: 320)
                        Rule()
                        Text("Next 14 Days").tvType(30, .medium)
                        Grid(horizontalSpacing: 20, verticalSpacing: 20) {
                            ForEach(0..<2, id: \.self) { row in
                                GridRow {
                                    ForEach(Array(dates.dropFirst(row * 7).prefix(7)), id: \.self) { date in
                                        dateButton(date, now: time.date, selected: day == date, clock: clock)
                                    }
                                }
                            }
                        }
                        .focusSection()
                    }
                    .padding(.vertical, 16)
                }
            }
        }
        .onChange(of: focus) { _, date in if let date { selection = date } }
    }

    private func dateButton(_ date: Date, now: Date, selected: Bool, clock: WeatherClock) -> some View {
        let instant = clock.calendar.isDate(date, inSameDayAs: now) ? now : date
        let phase = MoonPhaseCalculator.info(at: instant)
        return Button { selection = date } label: {
            VStack(spacing: 12) {
                MoonDisk(moon: phase).frame(width: 60, height: 60)
                Text(date.formatted(.monthDay, timezoneIdentifier: clock.timezoneIdentifier)).tvType(24, .medium)
            }
            .frame(maxWidth: .infinity, minHeight: 138)
            .background(RoundedRectangle(cornerRadius: 16).fill(.white.opacity(selected ? 0.10 : 0)))
        }
        .buttonStyle(FocusButtonStyle(inset: 0))
        .focused($focus, equals: date)
        .accessibilityValue(Text(phase.title + " " + (phase.illumination * 100).percent))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("lunar-day")
    }
}
