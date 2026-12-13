import SwiftUI

struct ConditionsDetail: View {
    @Environment(AppState.self) private var appState
    @State private var showsAlerts = false

    var body: some View {
        DetailPage(title: String(localized: "Current Conditions"), subtitle: appState.snapshot?.location.name) {
            if let snapshot = appState.snapshot {
                HStack(alignment: .top, spacing: 72) {
                    VStack(alignment: .leading, spacing: 28) {
                        HStack(spacing: 25) {
                            WeatherSymbol(code: snapshot.current.weatherCode, isDay: snapshot.current.isDay, size: 76, visibility: snapshot.current.visibility)
                            TemperatureText(value: snapshot.current.temperature, unit: appState.settings.temperatureUnit, fontSize: 118)
                        }
                        Rule()
                        TimelineView(.everyMinute) { time in
                            let advice = ClothingAdviceBuilder.make(from: snapshot.currentConditions(at: time.date))
                            Label(advice.outfit, systemImage: advice.index.symbolName)
                                .tvType(34, .medium).foregroundStyle(Color.raynGold)
                            Text(advice.detail).tvType(26).foregroundStyle(.white.opacity(0.8))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 12)
                        Button { showsAlerts = true } label: {
                            ActionLabel(title: String(localized: "Official Alerts"), symbol: "exclamationmark.shield")
                        }
                        .buttonStyle(FocusButtonStyle(radius: 33, inset: 0, filled: true))
                        .accessibilityIdentifier("official-alerts")
                    }
                    .frame(maxWidth: 518, alignment: .leading)
                    .focusSection()
                    Rule(vertical: true)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            TimelineView(.everyMinute) { time in
                                metricRows(snapshot, at: time.date)
                                let notices = WeatherAdvisoryBuilder.make(from: snapshot, at: time.date, system: appState.settings.measurementSystem)
                                ForEach(notices) { advisory in
                                    DetailReading {
                                        VStack(alignment: .leading, spacing: 10) {
                                            Label(advisory.title, systemImage: advisory.symbolName)
                                                .tvType(27, .semibold).foregroundStyle(Color.raynGold)
                                            Text(advisory.detail).tvType(25).foregroundStyle(.white.opacity(0.82))
                                        }
                                    }
                                    .accessibilityIdentifier("conditions-advisory")
                                }
                            }
                        }
                        .padding(12)
                    }
                    .focusSection()
                }
                .focusSection()
                .padding(.vertical, 16)
            }
        }
        .fullScreenCover(isPresented: $showsAlerts) {
            OfficialAlertsView().pausesRotation(.alerts)
        }
    }

    private func metricRows(_ snapshot: WeatherSnapshot, at now: Date) -> some View {
        let c = snapshot.current
        let settings = appState.settings
        let clock = settings.clock(for: snapshot)
        let today = snapshot.days(from: now, limit: 1).first { clock.calendar.isDate($0.date, inSameDayAs: now) }
        let units = settings.measurementSystem
        let pressure = units == .metric
            ? c.pressure.formattedNumber() + " hPa"
            : (c.pressure * 0.02953).formattedNumber(decimals: 2) + " inHg"
        // One focus stop per row lets a viewer scroll from the last
        // advisory back up to the measurements without leaving this page.
        return VStack(spacing: 12) {
            DetailReading {
                HStack {
                    MetricTile(symbol: "humidity", title: "Humidity", value: c.relativeHumidity.percent, accent: .raynIce)
                    MetricTile(symbol: "thermometer.low", title: "Dew Point", value: c.dewPoint.degrees(settings.temperatureUnit))
                    MetricTile(symbol: "eye", title: "Visibility", value: c.visibility.formattedDistance(system: units))
                }
            }
            .accessibilityIdentifier("conditions-moisture")
            Rule()
            DetailReading {
                HStack {
                    MetricTile(symbol: "wind", title: "Wind Speed", value: c.windSpeed.formattedSpeed(system: units))
                    MetricTile(symbol: "location.north", title: "Wind Direction",
                               value: c.windDirection.compassDirection + "  " + c.windDirection.formattedNumber() + "°")
                    MetricTile(symbol: "wind", title: "Wind Gusts", value: c.windGust.formattedSpeed(system: units))
                }
            }
            .accessibilityIdentifier("conditions-wind")
            Rule()
            DetailReading {
                HStack {
                    MetricTile(symbol: "sun.max", title: "UV Index",
                               value: c.uvIndex?.formattedNumber(decimals: 1) ?? "—", accent: .raynGold)
                    MetricTile(symbol: "barometer", title: "Pressure", value: pressure)
                    MetricTile(symbol: "cloud", title: "Total Cloud Cover", value: c.cloudCover.percent)
                }
            }
            .accessibilityIdentifier("conditions-sky")
            Rule()
            DetailReading {
                HStack {
                    MetricTile(symbol: "drop", title: "Precipitation", value: c.precipitation.formattedPrecipitation(system: units))
                    MetricTile(symbol: "sunrise", title: "Sunrise", value: clock.time(today?.sunrise), accent: .raynGold)
                    MetricTile(symbol: "sunset", title: "Sunset", value: clock.time(today?.sunset), accent: .raynGold)
                }
            }
            .accessibilityIdentifier("conditions-precipitation")
        }
    }
}

struct OfficialAlertsView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        DetailPage(title: String(localized: "Official Alerts"), subtitle: appState.snapshot?.location.name) {
            if let snapshot = appState.snapshot {
                TimelineView(.everyMinute) { timeline in
                    let active = snapshot.activeAlerts(at: timeline.date)
                    let clock = appState.settings.clock(for: snapshot)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 26) {
                            status(snapshot, isEmpty: active.isEmpty)
                            ForEach(active) { alert in
                                DetailReading {
                                    VStack(alignment: .leading, spacing: 15) {
                                        Text(alert.title).tvType(36, .semibold)
                                        Text(alert.issuer).foregroundStyle(Color.raynGold)
                                        HStack {
                                            Text(eventTime(alert.startDate, clock))
                                            Text(verbatim: " – ")
                                            Text(eventTime(alert.endDate, clock))
                                        }
                                        .monospacedDigit()
                                        .foregroundStyle(.white.opacity(0.77))
                                    }
                                }
                                .accessibilityAddTraits(.isHeader)
                                .accessibilityIdentifier("official-alert-heading")
                                if let body = alert.body, !body.isEmpty {
                                    AlertParagraphs(text: body).equatable()
                                }
                                if let url = alert.detailURL.flatMap(URL.init(string:)), url.scheme == "https" {
                                    Link("Source Details", destination: url)
                                        .foregroundStyle(Color.raynIce)
                                        .buttonStyle(FocusButtonStyle(inset: -10))
                                        .accessibilityIdentifier("official-alert-source")
                                }
                                Rule()
                            }
                        }
                        .tvType(27)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(22)
                    }
                    .focusSection()
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("official-alert-list")
                }
            }
        }
    }

    @ViewBuilder private func status(_ snapshot: WeatherSnapshot, isEmpty: Bool) -> some View {
        switch snapshot.alertAvailability {
        case .unavailable:
            Label("Alert updates unavailable", systemImage: "exclamationmark.shield").foregroundStyle(Color.raynGold)
            Button {
                appState.weather.refresh([.alerts], force: true)
            } label: {
                ActionLabel(title: String(localized: "Retry"), symbol: "arrow.clockwise")
            }
            .buttonStyle(FocusButtonStyle(inset: 0, filled: true))
            .disabled(appState.weather.isRefreshing(.alerts))
        case .unsupported:
            Text("Official alerts are not supported for this location.")
        case .available:
            if isEmpty {
                if appState.weather.isRefreshing(.alerts) { Text("Updating…") }
                else { Text("No active official alerts.") }
            }
        case nil:
            Text("Updating…")
        }
    }

    private func eventTime(_ date: Date, _ clock: WeatherClock) -> String {
        date.formatted(.monthDay, timezoneIdentifier: clock.timezoneIdentifier) + " " + clock.time(date)
    }
}

/// The minute timeline updates the list of active alerts. Reflow a body
/// only when its text changes, keeping focus state local to each section.
private struct AlertParagraphs: View, Equatable {
    let text: String

    var body: some View {
        let sections = AlertTextLayout.sections(text)
        ForEach(sections.indices, id: \.self) { index in
            DetailReading {
                Text(verbatim: sections[index].trimmingCharacters(in: .whitespacesAndNewlines))
                    .lineSpacing(7)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityIdentifier("official-alert-body")
        }
    }
}

private struct DetailReading<Content: View>: View {
    @ViewBuilder var content: Content
    @FocusState private var focused: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 17, style: .continuous)
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 19)
            .padding(.vertical, 15)
            .background(shape.fill(.white.opacity(focused ? 0.12 : 0)))
            .overlay(shape.strokeBorder(.white.opacity(focused ? 0.9 : 0), lineWidth: 3))
            .accessibilityElement(children: .combine)
            .focusable()
            .focused($focused)
    }
}
