import XCTest
@testable import RAYN

final class PresentationTests: XCTestCase {
    private func utc(_ value: String) throws -> Date {
        try XCTUnwrap(ISO8601DateFormatter().date(from: value))
    }

    func testCalendarAdvancesAcrossBothOffsetChangesAtLocalNoon() throws {
        let clock = WeatherClock(timezoneIdentifier: "America/New_York", format: .twentyFourHour)
        for (start, hours) in [("2026-03-07T19:00:00Z", 23), ("2026-10-31T16:00:00Z", 25)] {
            let days = clock.localNoons(startingAt: try utc(start), count: 14)
            XCTAssertEqual(days.count, 14)
            XCTAssertTrue(days.allSatisfy { clock.calendar.component(.hour, from: $0) == 12 })
            XCTAssertEqual(days[1].timeIntervalSince(days[0]), Double(hours * 3600))
            XCTAssertEqual(Set(days).count, 14)
        }
    }

    func testClockUsesSelectedCityAndDoesNotInventMissingEvents() throws {
        let clock = WeatherClock(timezoneIdentifier: "Asia/Kathmandu", format: .twentyFourHour)
        let date = try utc("2026-01-01T18:15:00Z")
        XCTAssertEqual(clock.calendar.component(.day, from: date), 2)
        XCTAssertEqual(clock.calendar.component(.hour, from: date), 0)
        XCTAssertEqual(clock.time(nil), "—")
        XCTAssertNil(DaylightInterval(sunrise: nil, sunset: date))
        XCTAssertNil(DaylightInterval(sunrise: date, sunset: date))
        XCTAssertEqual(DaylightInterval.label(.nan), "—")
    }

    func testDecemberMoonEventsMatchUSNOWithinThreeMinutes() throws {
        let conjunction = try utc("2026-12-09T00:52:00Z")
        let full = try utc("2026-12-24T01:28:00Z")
        for time in [conjunction, full] {
            let preceding = MoonPhaseCalculator.info(at: time.addingTimeInterval(-43_200))
            XCTAssertLessThan(abs(preceding.nextPhaseDate.timeIntervalSince(time)), 180)
            XCTAssertTrue(preceding.brightLimbAngle.isFinite)
        }
        XCTAssertLessThan(MoonPhaseCalculator.info(at: conjunction).illumination, 0.01)
        XCTAssertGreaterThan(MoonPhaseCalculator.info(at: full).illumination, 0.99)
    }

    func testHighPrecipitationProbabilityDoesNotAlwaysMeanRain() throws {
        var snapshot = WeatherSnapshot.testFixture
        snapshot.current.precipitationProbability = 93
        let umbrella = String(localized: "Rain is likely. Remember an umbrella.")
        for code in [56, 66, 71, 85, 95, 99] {
            snapshot.current.weatherCode = code
            XCTAssertFalse(ClothingAdviceBuilder.make(from: snapshot.current).detail.contains(umbrella))
            let items = WeatherAdvisoryBuilder.make(from: snapshot, at: snapshot.updatedAt)
            let chance = try XCTUnwrap(items.first { $0.id == "precipitation-chance" })
            XCTAssertTrue(chance.detail.contains("93%"))
        }
        snapshot.current.weatherCode = 61
        snapshot.current.windGust = 70
        XCTAssertFalse(ClothingAdviceBuilder.make(from: snapshot.current).detail.contains(umbrella))
    }

    func testUnrepresentableProviderNumbersDoNotTrapSummaries() {
        var snapshot = WeatherSnapshot.testFixture
        snapshot.airQuality?.europeanAQI = 1e20
        snapshot.current.windGust = 1e22
        for high in [1e23, -1e23] {
            snapshot.current.high = high
            let summary = WeatherSummaryBuilder.make(from: snapshot, at: snapshot.updatedAt)
            XCTAssertFalse(summary.headline.isEmpty)
            XCTAssertTrue(summary.detail.contains(String(localized: "Air-quality data is currently unavailable.")))
        }
    }

    func testHourlyRollForwardDropsSpentRainAndGusts() {
        var snapshot = WeatherSnapshot.testFixture
        snapshot.hourly[3].precipitationProbability = 99
        snapshot.hourly[3].windGust = 79
        let initial = WeatherAdvisoryBuilder.make(from: snapshot, at: snapshot.updatedAt)
        XCTAssertTrue(initial.contains { $0.id == "strong-wind" })
        XCTAssertTrue(initial.contains { $0.id == "precipitation-chance" })
        let next = snapshot.updatedAt.addingTimeInterval(4 * 3600)
        XCTAssertEqual(snapshot.hours(from: next).first?.time, next)
        XCTAssertEqual(snapshot.hours(from: next, includeCurrent: false).first?.time, next.addingTimeInterval(3600))
        XCTAssertEqual(snapshot.hours(from: next, limit: -2), [])
        let later = WeatherAdvisoryBuilder.make(from: snapshot, at: next)
        XCTAssertFalse(later.contains { ["strong-wind", "precipitation-chance"].contains($0.id) })
    }

    func testMidnightExpiresTheObservedHoursChanceBeforeAnotherPoll() throws {
        let observed = try utc("2026-08-13T15:45:00Z") // 23:45 Shanghai
        let midnight = try utc("2026-08-13T16:00:00Z")
        let received = midnight.addingTimeInterval(-15)
        var fixture = ForecastFixture(epoch: Int(observed.timeIntervalSince1970))
        fixture.hourly["precipitation_probability"] = [95] + Array(repeating: 0, count: 47)
        let payload = try JSONDecoder().decode(OpenMeteoForecastPayload.self, from: fixture.data())
        let snapshot = try OpenMeteoForecastProvider().makeSnapshot(
            from: payload, location: WeatherSnapshot.testFixture.location, fetchedAt: received
        )
        let clock = AppSettings().clock(for: snapshot)
        let umbrella = String(localized: "Rain is likely. Remember an umbrella.")
        for (date, probability) in [(received, 95.0), (midnight, 0.0)] {
            let conditions = snapshot.currentConditions(at: date)
            let home = HomeForecast(snapshot: snapshot, at: date, clock: clock, limit: 9)
            XCTAssertEqual(home.slots.first?.reading?.precipitationProbability, probability)
            XCTAssertEqual(conditions.temperature, snapshot.current.temperature)
            XCTAssertEqual(ClothingAdviceBuilder.make(from: conditions).detail.contains(umbrella), probability > 0)
            let advisories = WeatherAdvisoryBuilder.make(from: snapshot, at: date)
            XCTAssertEqual(advisories.contains { $0.id == "precipitation-chance" }, probability > 0)
            XCTAssertEqual(WeatherSummaryBuilder.make(from: snapshot, at: date).hasAlert, probability > 0)
        }
        XCTAssertEqual(snapshot.current.precipitationProbability, 95, "Keep the source observation intact")
        XCTAssertEqual(snapshot.hours(from: midnight).count, 24)
    }

    func testCurrentProbabilityFollowsARealSlotAndDoesNotBorrowFromTheFuture() {
        var snapshot = WeatherSnapshot.testFixture
        let start = snapshot.updatedAt
        snapshot.hourly[1].precipitationProbability = 92
        let next = start.addingTimeInterval(3_600)
        XCTAssertEqual(snapshot.currentConditions(at: next).precipitationProbability, 92)
        snapshot.hourly.remove(at: 1)
        XCTAssertNil(snapshot.currentConditions(at: next).precipitationProbability)
        XCTAssertEqual(snapshot.peakPrecipitationProbability(at: next), 72)
        XCTAssertNil(snapshot.peakPrecipitationProbability(at: start.addingTimeInterval(86_400)))
    }

    func testAirWindowRollsAtMidnightAndRetainsTheChosenInstantAndGaps() throws {
        var air = try XCTUnwrap(WeatherSnapshot.testFixture.airQuality)
        let source = try utc("2026-08-13T15:00:00Z") // 23:00 Shanghai
        air.updatedAt = source
        air.fetchedAt = source.addingTimeInterval(3_585)
        air.hourly = (0..<27).filter { $0 != 1 }.map { index in
            let date = source.addingTimeInterval(Double(index) * 3_600)
            return AirQualityPoint(time: date, value: Double(index), concentrations: ["o3": Double(index)])
        }
        let prior = air.hours(from: source.addingTimeInterval(3_599))
        let next = air.hours(from: source.addingTimeInterval(3_600))
        XCTAssertEqual(next.count, 24)
        XCTAssertEqual(next.first?.time, source.addingTimeInterval(3_600))
        XCTAssertNil(next.first?.value)
        XCTAssertEqual(next[5], prior[6])
        XCTAssertEqual(next.last?.value, 24)
        XCTAssertEqual(next.last?.concentrations?["o3"], 24)
        let delayed = air.hours(from: source.addingTimeInterval(2 * 3_600 + 44 * 60))
        XCTAssertEqual(delayed.first?.value, 2)
        XCTAssertEqual(delayed.last?.value, 25)
        XCTAssertEqual(air.updatedAt, source)
    }

    func testAirAxisKeepsBothOccurrencesOfTheRepeatedHour() throws {
        var air = try XCTUnwrap(WeatherSnapshot.testFixture.airQuality)
        air.updatedAt = try utc("2026-11-01T04:00:00Z")
        let first = try utc("2026-11-01T05:00:00Z")
        let second = try utc("2026-11-01T06:00:00Z")
        air.hourly = [AirQualityPoint(time: first, value: 20), AirQualityPoint(time: second, value: 72)]
        let points = air.hours(from: first)
        let clock = WeatherClock(timezoneIdentifier: "America/New_York", format: .twelveHour)
        XCTAssertEqual(clock.time(points[0].time), clock.time(points[1].time))
        XCTAssertNotEqual(clock.spokenTime(points[0].time), clock.spokenTime(points[1].time))
        XCTAssertEqual(air.hours(from: second).first, points[1])
        XCTAssertEqual(Set(points.map(\.time)).count, 24)
    }

    func testWarningsUseRequestedMeasurementSystem() throws {
        var snapshot = WeatherSnapshot.testFixture
        snapshot.current.windGust = 96
        snapshot.current.visibility = 0.5
        let warnings = WeatherAdvisoryBuilder.make(from: snapshot, at: snapshot.updatedAt, system: .imperial)
        let wind = try XCTUnwrap(warnings.first { $0.id == "strong-wind" })
        let fog = try XCTUnwrap(warnings.first { $0.id == "low-visibility" })
        XCTAssertTrue(wind.detail.contains(96.0.formattedSpeed(system: .imperial)))
        XCTAssertTrue(fog.detail.contains(0.5.formattedDistance(system: .imperial)))
    }

    func testDataSourceReceiptWindow() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertTrue(ObservationWindow.includes(now.addingTimeInterval(-3600), received: now))
        XCTAssertFalse(ObservationWindow.includes(now.addingTimeInterval(-86_400), received: now))
        XCTAssertFalse(ObservationWindow.includes(now.addingTimeInterval(601), received: now))
    }

    func testChartScaleSurvivesConstantOrMissingData() {
        let flat = PlotScale([0, 0, .nan, .infinity], minimumSpan: 5)
        XCTAssertEqual(flat.fraction(0), 0.5)
        XCTAssertEqual(flat.fraction(.nan), 0)
        XCTAssertEqual(flat.fraction(-1000), 0)
        XCTAssertEqual(flat.fraction(1000), 1)
        let bars = PlotScale([0, 0], minimumSpan: 20, includeZero: true)
        XCTAssertEqual(bars.fraction(0), 0)
        XCTAssertEqual(bars.fraction(10), 0.5)
    }

    func testAQIThresholdsUseInclusiveBands() {
        for cutoff in [20.0, 40.0, 60.0, 80.0, 100.0] {
            XCTAssertEqual(AirQualitySnapshot.colorCode(for: cutoff), AirQualitySnapshot.colorCode(for: cutoff - 1))
            XCTAssertNotEqual(AirQualitySnapshot.colorCode(for: cutoff), AirQualitySnapshot.colorCode(for: cutoff.nextUp))
        }
    }

    func testRadarRejectsLateCompletionEvenAfterReturningToSameIndex() throws {
        var player = RadarPlayback()
        player.replace(with: WeatherSnapshot.testFixture.radar, autoplay: true)
        let original = try XCTUnwrap(player.pending)
        player.step(-1)
        player.step(1)
        let recent = try XCTUnwrap(player.pending)
        XCTAssertEqual(original.index, recent.index)
        XCTAssertFalse(player.presented(original))
        XCTAssertNil(player.displayedFrame)
        XCTAssertTrue(player.presented(recent, loadingMore: true))
        player.toggle()
        XCTAssertNil(player.readyToAdvance)
        player.settled(recent)
        XCTAssertEqual(player.readyToAdvance, recent)
        player.advance(after: recent)
        XCTAssertEqual(player.displayedFrame, recent.frame)
        XCTAssertNotNil(player.pending)
    }

    func testLegacySettingsKeepExplicitChoicesAndNormalizeOrder() throws {
        let input = Data(#"{"useCurrentLocation":false,"temperatureUnit":"fahrenheit","sceneOrder":["hourly","hourly","unknown","current"],"rotationSeconds":900}"#.utf8)
        let settings = try JSONDecoder().decode(AppSettings.self, from: input)
        XCTAssertFalse(settings.useCurrentLocation)
        XCTAssertEqual(settings.temperatureUnit, .fahrenheit)
        XCTAssertEqual(settings.rotationSeconds, 30)
        XCTAssertEqual(Array(settings.visibleScenes.prefix(2)), [.hourly, .current])
        XCTAssertFalse(settings.visibleScenes.contains(.airQuality))
        XCTAssertEqual(Set(settings.orderedScenes), Set(BroadcastScene.allCases))
    }

    @MainActor
    func testRotationWaitsForAllSheetsAndAnEntireNewInterval() {
        var now = ContinuousClock.Instant.now
        var settings = AppSettings()
        settings.automaticRotation = true
        settings.rotationSeconds = 12
        let nav = BroadcastNavigator(settings: settings, now: { now })
        nav.setActive(true)
        defer { nav.setActive(false) }
        nav.setOverlay(.conditions, presented: true)
        nav.setOverlay(.alerts, presented: true)
        nav.setOverlay(.conditions, presented: false)
        now += .seconds(14)
        nav.processDeadlines()
        XCTAssertEqual(nav.scene, .current)
        nav.setOverlay(.alerts, presented: false)
        now += .seconds(11)
        nav.processDeadlines()
        XCTAssertEqual(nav.scene, .current)
        now += .seconds(1)
        nav.processDeadlines()
        XCTAssertEqual(nav.scene, .hourly)
    }

    func testMarineDetailStartsOnObservationThenFutureHoursOnly() throws {
        var sea = try XCTUnwrap(WeatherSnapshot.testFixture.marine)
        let current = sea.observation
        XCTAssertEqual(sea.waveTimeline, [current])
        var prior = current
        prior.time = current.time.addingTimeInterval(-900)
        prior.waveHeight = 0.12
        var duplicate = current
        duplicate.waveHeight = 0.13
        var future = current
        future.time = current.time.addingTimeInterval(2700)
        var beyond = current
        beyond.time = current.time.addingTimeInterval(86_400)
        sea.hourly = [prior, duplicate, future, beyond]
        XCTAssertEqual(sea.waveTimeline, [current, future])
    }

    func testHomeSlotsRespectEventTimesAndDoNotInventWeather() {
        var snapshot = WeatherSnapshot.testFixture
        let date = snapshot.updatedAt
        let clock = WeatherClock(timezoneIdentifier: snapshot.timezoneIdentifier, format: .twentyFourHour)
        snapshot.daily[0].sunrise = nil
        snapshot.daily[0].sunset = date.addingTimeInterval(5400)
        let preview = HomeForecast(snapshot: snapshot, at: date, clock: clock, limit: 9)
        XCTAssertEqual(preview.slots.count, 9)
        XCTAssertEqual(preview.slots.first?.id, .now)
        XCTAssertEqual(preview.slots[0].reading?.temperature, snapshot.current.temperature)
        XCTAssertEqual(preview.slots[1].time, date.addingTimeInterval(3600))
        XCTAssertEqual(preview.slots[2].sunrise, false)
        XCTAssertNil(preview.slots[2].reading)
        XCTAssertEqual(preview.slots[3].time, date.addingTimeInterval(7200))
        let after = HomeForecast(snapshot: snapshot, at: date.addingTimeInterval(5400), clock: clock, limit: 7)
        XCTAssertTrue(after.slots.allSatisfy { $0.sunrise == nil })
        XCTAssertEqual(after.slots[1].time, date.addingTimeInterval(7200))
        XCTAssertTrue(HomeForecast(snapshot: snapshot, at: date, clock: clock, limit: 0).slots.isEmpty)
    }

    func testLowVisibilitySymbolsMatchReadingsAndNeverHideStorms() {
        XCTAssertEqual(WeatherCodeMapper.symbol(for: 0, isDay: true, visibility: 4), "cloud.fog.fill")
        XCTAssertEqual(WeatherCodeMapper.symbol(for: 0, isDay: true, visibility: 5), "sun.max.fill")
        XCTAssertEqual(WeatherCodeMapper.symbol(for: 95, isDay: false, visibility: 1), "cloud.bolt.rain.fill")
    }

    func testSunriseAfterMidnightOpensTomorrowsForecast() throws {
        var snapshot = WeatherSnapshot.testFixture
        let start = try utc("2026-12-13T15:48:00Z") // 23:48 in Shanghai
        let clock = WeatherClock(timezoneIdentifier: "Asia/Shanghai", format: .twentyFourHour)
        snapshot.timezoneIdentifier = clock.timezoneIdentifier
        var today = snapshot.daily[0]
        today.date = clock.calendar.startOfDay(for: start)
        today.sunset = start.addingTimeInterval(-5 * 3600)
        today.sunrise = nil
        var tomorrow = today
        tomorrow.date = try utc("2026-12-13T16:00:00Z")
        tomorrow.sunrise = try utc("2026-12-13T22:44:00Z")
        tomorrow.sunset = nil
        snapshot.daily = [today, tomorrow]
        for i in snapshot.hourly.indices {
            snapshot.hourly[i].time = tomorrow.date.addingTimeInterval(Double(i) * 3600)
        }
        let slots = HomeForecast(snapshot: snapshot, at: start, clock: clock, limit: 9).slots
        let event = try XCTUnwrap(slots.first { $0.sunrise == true })
        XCTAssertEqual(event.eventDay, tomorrow.date)
        XCTAssertEqual(event.time, tomorrow.sunrise)
        XCTAssertNil(event.reading)
        XCTAssertTrue(slots.filter { $0.reading != nil }.allSatisfy { $0.eventDay == nil })
    }

    func testExactSolarHourAndRepeatedCivilTimeKeepDistinctIDs() throws {
        var snapshot = WeatherSnapshot.testFixture
        let start = try utc("2026-11-01T04:00:00Z")
        let zone = "America/New_York"
        let clock = WeatherClock(timezoneIdentifier: zone, format: .twelveHour)
        snapshot.timezoneIdentifier = zone
        snapshot.daily[0].date = start
        snapshot.daily[0].sunset = nil
        snapshot.daily[0].sunrise = start.addingTimeInterval(7 * 3600)
        for i in snapshot.hourly.indices {
            snapshot.hourly[i].time = start.addingTimeInterval(Double(i) * 3600)
        }
        let preview = HomeForecast(snapshot: snapshot, at: start, clock: clock, limit: 9)
        XCTAssertEqual(preview.slots[1].title, preview.slots[2].title)
        XCTAssertTrue(clock.spokenTime(snapshot.hourly[1].time).hasSuffix("UTC-04:00"))
        XCTAssertTrue(clock.spokenTime(snapshot.hourly[2].time).hasSuffix("UTC-05:00"))
        XCTAssertEqual(clock.spokenTime(start), clock.time(start))
        XCTAssertEqual(Set(preview.slots.map(\.id)).count, 9)
        XCTAssertEqual(preview.slots[7].time, preview.slots[8].time)
        XCTAssertNil(preview.slots[7].sunrise)
        XCTAssertEqual(preview.slots[8].sunrise, true)
        let nepal = WeatherClock(timezoneIdentifier: "Asia/Kathmandu", format: .twentyFourHour)
        XCTAssertEqual(nepal.hourLabel(start), nepal.time(start))
    }

    func testHomeTrendUsesContinuousForecastHours() {
        let snapshot = WeatherSnapshot.testFixture
        let now = snapshot.updatedAt
        var future = snapshot.hours(from: now, includeCurrent: false)
        var current = snapshot.current
        func trend() -> HomeForecast.Trend {
            HomeForecast.Trend(current: current, forecast: future, now: now)
        }
        XCTAssertEqual(trend(), .chance(future[2].time, 72))
        for i in future.indices {
            future[i].precipitationProbability = 0
            future[i].precipitation = 0
            future[i].weatherCode = i < 2 ? 0 : 2
        }
        current.weatherCode = 0
        XCTAssertEqual(trend(), .cloudier(future[2].time))
        future[3].weatherCode = 0
        future[5].weatherCode = 0
        XCTAssertEqual(trend(), .hourly)
        future[2].weatherCode = 0
        future[4].weatherCode = 0
        XCTAssertEqual(trend(), .clear)
        current.weatherCode = 3
        XCTAssertEqual(trend(), .clearing(future[0].time))
        future.remove(at: 4)
        XCTAssertEqual(trend(), .hourly)
        future.removeAll()
        XCTAssertEqual(trend(), .hourly)
    }

    func testHomeTrendDoesNotPromiseAStopInIntermittentRain() {
        let snapshot = WeatherSnapshot.testFixture
        var current = snapshot.current
        current.weatherCode = 51
        var future = snapshot.hours(from: snapshot.updatedAt, includeCurrent: false)
        func trend() -> HomeForecast.Trend {
            HomeForecast.Trend(current: current, forecast: future, now: snapshot.updatedAt)
        }
        for i in future.indices {
            future[i].precipitationProbability = 90
            future[i].weatherCode = 51
            future[i].precipitation = 0.1
        }
        XCTAssertEqual(trend(), .continuedDrizzle)
        future[0].weatherCode = 71
        XCTAssertEqual(trend(), .continuedPrecipitation)
        for i in future.indices { future[i].weatherCode = 85 }
        XCTAssertEqual(trend(), .continuedSnow)
        for i in [2, 5, 4] {
            future[i].precipitationProbability = 15
            future[i].weatherCode = 3
            future[i].precipitation = 0
            if i != 4 { XCTAssertEqual(trend(), .hourly) }
        }
        XCTAssertEqual(trend(), .easing(future[4].time))
        future[5].precipitationProbability = 60
        XCTAssertEqual(trend(), .hourly)
    }

    func testTintRespectsPhysicalTemperatureAndBounds() {
        XCTAssertEqual(HomeForecast.temperatureTint(-80), HomeForecast.temperatureTint(-20))
        XCTAssertEqual(HomeForecast.temperatureTint(60), HomeForecast.temperatureTint(39))
        XCTAssertEqual(HomeForecast.temperatureTint(9), 0x65e2ce)
        XCTAssertNotEqual(HomeForecast.temperatureTint(9), HomeForecast.temperatureTint(10))
        XCTAssertEqual(HomeForecast.temperatureTint(.nan), 0xffffff)
    }
}
