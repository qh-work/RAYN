import SwiftUI

struct HomeHours: View {
    let snapshot: WeatherSnapshot
    let preview: HomeForecast
    let clock: WeatherClock
    let now: Date
    let openHour: (Date?) -> Void
    let openConditions: () -> Void
    let openAlerts: () -> Void
    @Environment(AppState.self) private var appState

    @State private var showsEventDay = false
    @State private var eventSelection: Date?

    private var canOpen: Bool { appState.visibleScenes.contains(.hourly) && preview.slots.count > 1 }

    var body: some View {
        let rain = preview.slots.contains { ($0.reading?.precipitationProbability ?? 0) >= 20 }
        // Keep an even cadence for short labels. Give long translations
        // such as Sonnenuntergang more room without losing a forecast hour.
        let labels = [String(localized: "Sunrise"), String(localized: "Sunset")]
        let eventWidth: CGFloat = labels.contains { $0.count > 9 } ? 1.5 : 1
        let columns = preview.slots.reduce(CGFloat.zero) { $0 + ($1.sunrise == nil ? 1 : eventWidth) }
        VStack(spacing: 0) {
            heading.frame(height: 48).padding(.horizontal, 10)
            GeometryReader { geometry in
                let width = geometry.size.width / max(1, columns)
                if preview.slots.count > 1 {
                    HStack(spacing: 0) {
                        ForEach(preview.slots) { slot in
                            column(slot, rain: rain)
                                .frame(width: width * (slot.sunrise == nil ? 1 : eventWidth), height: geometry.size.height)
                        }
                    }
                } else {
                    Text("No hourly data is available").tvType(24)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 6)
        }
        .background(HomePanel())
        .fullScreenCover(isPresented: $showsEventDay) {
            DayDetail(selection: $eventSelection).pausesRotation(.dailyDetail)
        }
    }

    @ViewBuilder private var heading: some View {
        let status = OfficialAlertStatus(snapshot: snapshot, at: now, refreshing: appState.weather.isRefreshing(.alerts))
        if let alert = snapshot.activeAlerts(at: now).first {
            HomeLink(identifier: "official-alerts", action: openAlerts) {
                HomeHeading(symbol: "exclamationmark.triangle.fill", title: alert.title,
                            detail: status.canRetry ? status.title : String(localized: "Official Alerts"), warning: true)
                    .accessibilityLabel(Text(String(localized: "Official Alerts") + ", " + alert.title))
            }
        } else {
            GeometryReader { size in
                HStack(spacing: 6) {
                    forecastHeading
                    Rule(vertical: true).padding(.vertical, 11)
                    HomeLink(identifier: "home-alert-status", action: openAlerts) {
                        HomeHeading(symbol: "exclamationmark.shield", title: String(localized: "Official Alerts"),
                                    warning: status.canRetry, inset: 7)
                            .accessibilityValue(Text(ChinaBulletinArea.includes(snapshot.location) && status == .unsupported
                                                      ? String(localized: "Recent official bulletins") : status.title))
                    }
                    .frame(width: size.size.width * 0.215)
                }
            }
        }
    }

    @ViewBuilder private var forecastHeading: some View {
        let risks = WeatherAdvisoryBuilder.risks(from: snapshot, at: now,
                                                 system: appState.settings.measurementSystem,
                                                 unit: appState.settings.temperatureUnit)
        if let risk = risks.first {
            HomeLink(identifier: "weather-advisory", action: openConditions) {
                HomeHeading(symbol: risk.symbolName, title: String(localized: "Weather risks") + " · " + risk.title,
                            detail: risk.timeLabel(at: now, clock: clock), warning: true)
                    .accessibilityHint(Text(risk.detail))
            }
        } else {
            HomeLink(identifier: "hourly-summary", action: canOpen ? { openHour(nil) } : nil) {
                let title = String(localized: "Hourly Forecast")
                HomeHeading(symbol: "clock", title: title, detail: preview.headline == title ? nil : preview.headline)
                    .accessibilityHint(Text(canOpen ? String(localized: "Next 24 Hours") : ""))
            }
        }
    }

    @ViewBuilder private func column(_ slot: HomeForecast.Slot, rain: Bool) -> some View {
        let value = HomeHour(slot: slot, clock: clock, unit: appState.settings.temperatureUnit, showsRain: rain)
        if let date = slot.eventDay {
            // Astronomy opens on the current day. A post-midnight event
            // instead leads to the matching date in the forecast.
            let today = clock.calendar.isDate(date, inSameDayAs: now)
            let destination: BroadcastScene = today ? .astronomy : .daily
            HomeLink(identifier: "solar-event", action: appState.visibleScenes.contains(destination) ? {
                if today {
                    appState.select(scene: .astronomy)
                } else {
                    eventSelection = date
                    showsEventDay = true
                }
            } : nil) { value }
        } else {
            HomeLink(identifier: slot.time == nil ? "hour-now" : "hour-preview",
                     action: canOpen ? { openHour(slot.time) } : nil) { value }
        }
    }
}

private struct HomeHour: View {
    let slot: HomeForecast.Slot
    let clock: WeatherClock
    let unit: TemperatureUnit
    let showsRain: Bool
    @Environment(\.raynLayoutScale) private var scale

    var body: some View {
        let event = slot.sunrise == true ? String(localized: "Sunrise") : String(localized: "Sunset")
        VStack(spacing: 0) {
            Text(slot.title).tvType(21, slot.time == nil ? .semibold : .medium)
                .singleLine(0.65)
                .frame(height: 26 * scale)
            Spacer(minLength: 0)
            if let reading = slot.reading {
                WeatherSymbol(code: reading.weatherCode, isDay: reading.isDay, size: 34, visibility: reading.visibility)
                if showsRain {
                    Text(reading.precipitationProbability?.percent ?? "")
                        .tvType(18, .medium).foregroundStyle(Color(hex: 0xC2ECFF))
                        .frame(height: 22 * scale)
                        .opacity((reading.precipitationProbability ?? 0) >= 20 ? 1 : 0)
                }
                Spacer(minLength: 0)
                Text(reading.temperature.degrees(unit)).tvType(26, .medium).singleLine()
                    .frame(height: 32 * scale)
            } else if let sunrise = slot.sunrise {
                Image(systemName: sunrise ? "sunrise.fill" : "sunset.fill")
                    .resizable().scaledToFit().foregroundStyle(Color.raynGold)
                    .frame(width: 34 * scale, height: 34 * scale)
                if showsRain { Spacer(minLength: 0).frame(height: 22 * scale) }
                Spacer(minLength: 0)
                Text(event).tvType(20, .medium).singleLine(0.65)
                    .frame(height: 32 * scale)
            }
        }
        .padding(.vertical, 5)
        .monospacedDigit()
        .padding(.horizontal, 5)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(label(event: event)))
        .accessibilityValue(Text(value))
    }

    private func label(event: String) -> String {
        let time = slot.time.map { clock.spokenTime($0) } ?? slot.title
        guard let reading = slot.reading else { return event + " " + time }
        return time + "  " + WeatherCodeMapper.description(for: reading.weatherCode, isDay: reading.isDay,
                                                          visibility: reading.visibility)
    }

    private var value: String {
        guard let reading = slot.reading else { return slot.eventDay.map(clock.dateLabel) ?? "" }
        let temperature = reading.temperature.degrees(unit)
        guard let probability = reading.precipitationProbability else { return temperature }
        return temperature + ", " + String(localized: "Precipitation Chance") + " " + probability.percent
    }
}

struct HomeDays: View {
    let days: [DailyForecastPoint]
    let clock: WeatherClock
    let now: Date
    let current: Double?
    @Environment(AppState.self) private var appState
    @FocusState private var focused: Date?
    @State private var selection: Date?
    @State private var showsDay = false

    var body: some View {
        let canOpen = !days.isEmpty && appState.visibleScenes.contains(.daily)
        let range = PlotScale(days.flatMap { [$0.low, $0.high] }, minimumSpan: 4)
        let calendar = clock.calendar
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now)
        VStack(spacing: 0) {
            HomeLink(identifier: "daily-summary", action: canOpen ? { appState.select(scene: .daily) } : nil) {
                HomeHeading(symbol: "calendar",
                            title: canOpen ? String(localized: "10-Day Forecast") : String(localized: "Forecast"))
            }
            .frame(height: 48)
            Rule().padding(.horizontal, 10)
            if days.isEmpty {
                Text("No reading").tvType(24).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ForEach(days) { day in
                    let today = calendar.isDate(day.date, inSameDayAs: now)
                    let next = tomorrow.map { calendar.isDate(day.date, inSameDayAs: $0) } ?? false
                    let row = HomeDayRow(day: day, clock: clock, today: today, tomorrow: next, range: range,
                                         current: today ? current : nil, unit: appState.settings.temperatureUnit)
                    if canOpen {
                        Button {
                            selection = day.date
                            showsDay = true
                        } label: { row }
                        .buttonStyle(FocusButtonStyle(radius: 16, inset: -1))
                        .focused($focused, equals: day.date)
                        .accessibilityHint("Press Select to view detailed weather")
                        .accessibilityIdentifier("day-preview")
                    } else { row }
                    if day.date != days.last?.date { Rule().padding(.horizontal, 10) }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 7)
        .background(HomePanel())
        .fullScreenCover(isPresented: $showsDay, onDismiss: { restoreDayFocus() }) {
            DayDetail(selection: $selection).pausesRotation(.dailyDetail)
        }
    }

    private func restoreDayFocus() {
        // Detail can navigate beyond the home preview, or across midnight.
        guard let selection else { return }
        focused = days.last(where: { $0.date <= selection })?.date ?? days.first?.date
    }
}

private struct HomeDayRow: View {
    let day: DailyForecastPoint
    let clock: WeatherClock
    let today: Bool
    let tomorrow: Bool
    let range: PlotScale
    let current: Double?
    let unit: TemperatureUnit

    private var title: String {
        if today { return String(localized: "Today") }
        if tomorrow { return String(localized: "Tomorrow") }
        return day.date.formatted(.shortWeekday, timezoneIdentifier: clock.timezoneIdentifier)
    }

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            HStack(spacing: 0) {
                Text(title).tvType(23, .medium).frame(width: width * 0.21, alignment: .leading)
                WeatherSymbol(code: day.weatherCode, isDay: true, size: 31).frame(width: width * 0.08)
                Text(day.precipitationProbability.percent).tvType(20, .medium)
                    .foregroundStyle(Color(hex: 0xC2ECFF))
                    .opacity(day.precipitationProbability >= 20 ? 1 : 0)
                    .padding(.leading, 4)
                    .frame(width: width * 0.13, alignment: .leading)
                Text(day.low.degrees(unit)).foregroundStyle(.white.opacity(0.82))
                    .frame(width: width * 0.116, alignment: .trailing)
                WeatherRangeBar(day: day, range: range, current: current)
                    .padding(.leading, 16)
                    .padding(.trailing, 8)
                Text(day.high.degrees(unit)).frame(width: width * 0.123, alignment: .trailing)
            }
            .tvType(24, .medium)
            .singleLine(0.68)
            .monospacedDigit()
            .frame(width: width, height: geometry.size.height)
        }
        .padding(.horizontal, 10)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(clock.dateLabel(day.date) + "  " + WeatherCodeMapper.description(for: day.weatherCode, isDay: true)))
        .accessibilityValue(Text(day.highLowDescription(in: unit) + ", " + String(localized: "Precipitation Chance") +
                                 " " + day.precipitationProbability.percent))
    }
}

/// A hidden destination keeps the reading legible without leaving a dead
/// stop in the focus path or announcing an unavailable button to VoiceOver.
private struct HomeLink<Content: View>: View {
    let identifier: String
    let action: (() -> Void)?
    @ViewBuilder var content: Content

    var body: some View {
        if let action {
            Button(action: action) { content }
                .buttonStyle(FocusButtonStyle(radius: 16, inset: 1))
                .accessibilityIdentifier(identifier)
        } else { content }
    }
}
