import SwiftUI

struct ConditionsDetail: View {
    @Environment(AppState.self) private var appState
    @State private var showsAlerts = false

    var body: some View {
        DetailPage(title: String(localized: "Current Conditions"), subtitle: appState.snapshot?.location.name) {
            if let snapshot = appState.snapshot {
                HStack(alignment: .top, spacing: 72) {
                    VStack(alignment: .leading, spacing: 22) {
                        HStack(spacing: 25) {
                            WeatherSymbol(code: snapshot.current.weatherCode, isDay: snapshot.current.isDay, size: 76, visibility: snapshot.current.visibility)
                            TemperatureText(value: snapshot.current.temperature, unit: appState.settings.temperatureUnit, fontSize: 118)
                        }
                        Rule()
                        TimelineView(.everyMinute) { time in
                            let current = snapshot.current
                            let advice = snapshot.clothingAdvice(at: time.date)
                            let air = current.feelsLike?.isFinite != true
                            let basis = air ? String(localized: "Temperature") : String(localized: "Feels Like")
                            let value = current.clothingTemperature.degrees(appState.settings.temperatureUnit)
                            VStack(alignment: .leading, spacing: 13) {
                                Text(String(localized: "Clothing Index") + "  ·  " + advice.index.title)
                                    .tvType(27, .semibold)
                                    .singleLine()
                                    .accessibilityAddTraits(.isHeader)
                                    .accessibilityIdentifier("clothing-index")
                                Text(basis + " " + value).tvType(24, .medium).foregroundStyle(.white.opacity(0.76))
                                Label(advice.outfit, systemImage: advice.index.symbolName)
                                    .tvType(34, .medium).foregroundStyle(Color.raynGold)
                                    .lineLimit(2).minimumScaleFactor(0.78)
                                Text(advice.detail).tvType(25).foregroundStyle(.white.opacity(0.84))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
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
                                ForecastRisks(snapshot: snapshot, now: time.date)
                                metricRows(snapshot, at: time.date)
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
        // One focus stop per row lets a viewer scroll between risks and
        // measurements in both directions without leaving this page.
        return VStack(spacing: 12) {
            DetailReading {
                HStack {
                    MetricTile(symbol: "humidity", title: "Humidity", value: c.relativeHumidity.percent, accent: .raynIce)
                    MetricTile(symbol: "thermometer.low", title: "Dew Point", value: c.dewPoint.degrees(settings.temperatureUnit))
                    MetricTile(symbol: "eye", title: "Visibility", value: c.visibility?.formattedDistance(system: units) ?? "—")
                }
            }
            .accessibilityIdentifier("conditions-moisture")
            Rule()
            DetailReading {
                HStack {
                    MetricTile(symbol: "wind", title: "Wind Speed", value: c.windSpeed.formattedSpeed(system: units))
                    MetricTile(symbol: "location.north", title: "Wind Direction",
                               value: c.windDirection.compassDirection + "  " + c.windDirection.formattedNumber() + "°")
                    MetricTile(symbol: "wind", title: "Wind Gusts", value: c.windGust?.formattedSpeed(system: units) ?? "—")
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

private struct ForecastRisks: View {
    let snapshot: WeatherSnapshot
    let now: Date
    @Environment(AppState.self) private var appState

    var body: some View {
        let settings = appState.settings
        let clock = settings.clock(for: snapshot)
        let items = WeatherAdvisoryBuilder.risks(from: snapshot, at: now, system: settings.measurementSystem,
                                                 unit: settings.temperatureUnit)
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(String(localized: "Weather risks") + "  ·  " + String(localized: "Next 6 hours"))
                    .tvType(29, .semibold).accessibilityAddTraits(.isHeader)
                Text(String(localized: "RAYN forecast estimate") + "  ·  " + snapshot.source +
                     "  ·  " + clock.spokenTime(snapshot.updatedAt))
                    .tvType(22).foregroundStyle(.white.opacity(0.78))
            }
            .padding(.horizontal, 19)
            ForEach(items) { risk in
                DetailReading {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 18) {
                            Label(risk.title, systemImage: risk.symbolName)
                                .tvType(27, .semibold).foregroundStyle(Color.raynGold)
                            Text(risk.timeLabel(at: now, clock: clock)).tvType(24, .medium).monospacedDigit()
                        }
                        Text(risk.detail).tvType(25).foregroundStyle(.white.opacity(0.86))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityIdentifier("conditions-advisory")
            }
            Rule()
        }
    }
}

struct OfficialAlertsView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        DetailPage(title: String(localized: "Official Alerts"), subtitle: appState.snapshot?.location.name) {
            if let snapshot = appState.snapshot {
                TimelineView(.everyMinute) { timeline in
                    let now = max(timeline.date, Date())
                    let active = snapshot.activeAlerts(at: now)
                    let clock = appState.settings.clock(for: snapshot)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 26) {
                            status(snapshot, at: now, clock: clock)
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
                            if ChinaBulletinArea.includes(snapshot.location) {
                                ChinaBulletinSection(location: snapshot.location, clock: clock, now: now)
                                    .id(snapshot.location)
                            }
                            ForecastRisks(snapshot: snapshot, now: now)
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

    @ViewBuilder private func status(_ snapshot: WeatherSnapshot, at now: Date, clock: WeatherClock) -> some View {
        let refreshing = appState.weather.isRefreshing(.alerts)
        let status = OfficialAlertStatus(snapshot: snapshot, at: now, refreshing: refreshing)
        if status != .unsupported || !ChinaBulletinArea.includes(snapshot.location) {
            if status != .active {
                Label(status.title, systemImage: "exclamationmark.shield")
                    .foregroundStyle(status.canRetry ? Color.raynGold : Color.white)
            }
            if let source = snapshot.alertSource, let checked = snapshot.alertsCheckedAt {
                Text(source + "  ·  " + L10n.format("Checked %@", eventTime(checked, clock)))
                    .tvType(23).foregroundStyle(.white.opacity(0.77))
            }
            if status.canRetry {
                Button {
                    appState.weather.refresh([.alerts], force: true)
                } label: {
                    ActionLabel(title: String(localized: "Retry"), symbol: "arrow.clockwise")
                }
                .buttonStyle(FocusButtonStyle(inset: 0, filled: true))
                .disabled(refreshing)
            }
        }
    }

    private func eventTime(_ date: Date, _ clock: WeatherClock) -> String {
        date.formatted(.monthDay, timezoneIdentifier: clock.timezoneIdentifier) + " " + clock.time(date)
    }
}

/// This view is mounted only inside the official-alerts detail sheet.
/// Retry is explicit, so minute ticks cannot trigger background requests.
private struct ChinaBulletinSection: View {
    let location: SavedLocation
    let clock: WeatherClock
    let now: Date
    @State private var attempt = 0
    @State private var phase: Phase = .loading

    private enum Phase {
        case loading, noArea, failed
        case loaded(ChinaBulletinReport)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("Recent official bulletins").tvType(32, .semibold).accessibilityAddTraits(.isHeader)
            Text(DataAttribution.cma.title).tvType(23, .medium).foregroundStyle(Color.raynIce)
            Text("Selected notices from the past 24 hours. Each applies to the named area and may have ended.")
                .tvType(25).foregroundStyle(.white.opacity(0.81))
                .fixedSize(horizontal: false, vertical: true)
        }
        .task(id: attempt) { await load() }

        switch phase {
        case .loading:
            Text("Updating…")
        case .noArea:
            Text("Check the China Meteorological Administration for local warnings.")
        case .failed:
            Text("Bulletin updates unavailable").foregroundStyle(Color.raynGold)
            Text("Check the China Meteorological Administration for local warnings.")
            retry
        case .loaded(let report):
            // A request can finish between minute ticks. Never compare
            // a freshly received result to the prior minute's timestamp.
            let date = max(now, Date())
            let items = report.items.filter { $0.canShow(at: date) }
            Text(L10n.format("Checked %@", timestamp(report.checkedAt))).tvType(23).foregroundStyle(.white.opacity(0.78))
            if !report.fresh(at: date) {
                Text("Alert information is out of date.").foregroundStyle(Color.raynGold)
                retry
            } else if report.partial {
                Text("Only some recent notices could be checked.").foregroundStyle(Color.raynGold)
            } else if items.isEmpty {
                Text("No matching notices in the recent feed.")
            }
            if items.isEmpty || report.partial {
                Text("Check the China Meteorological Administration for local warnings.")
            }
            ForEach(items) { item in
                DetailReading {
                    VStack(alignment: .leading, spacing: 11) {
                        Text(verbatim: item.issueArea).tvType(26, .medium).foregroundStyle(Color.raynIce)
                        if item.cancelled { Text("Cancellation").tvType(25, .semibold) }
                        Text(verbatim: item.headline).tvType(32, .semibold).fixedSize(horizontal: false, vertical: true)
                        Text(L10n.format("Issued %@", timestamp(item.sent))).tvType(24).monospacedDigit()
                        if let expiry = item.expires, !item.cancelled {
                            Text(L10n.format("Expires %@", timestamp(expiry))).tvType(24).monospacedDigit()
                        }
                    }
                }
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("bulletin-heading")
                AlertParagraphs(text: item.body).equatable()
                Rule()
            }
        }
    }

    private var retry: some View {
        Button { attempt += 1 } label: {
            ActionLabel(title: String(localized: "Retry"), symbol: "arrow.clockwise")
        }
        .buttonStyle(FocusButtonStyle(inset: 0, filled: true))
    }

    private func timestamp(_ date: Date) -> String {
        date.formatted(.monthDay, timezoneIdentifier: clock.timezoneIdentifier) + " " + clock.spokenTime(date)
    }

    @MainActor private func load() async {
        #if DEBUG
        if UITestWeather.isEnabled { phase = .noArea; return }
        #endif
        phase = .loading
        do {
            let report = try await ChinaBulletinProvider.shared.load(for: location)
            try Task.checkCancellation()
            phase = report.map(Phase.loaded) ?? .noArea
        } catch {
            if !Task.isCancelled { phase = .failed }
        }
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
