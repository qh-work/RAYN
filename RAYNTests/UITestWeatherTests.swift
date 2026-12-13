#if DEBUG
import XCTest
@testable import RAYN

final class UITestWeatherTests: XCTestCase {
    func testPublicCityCapturesAndRegularRunsDoNotOptIntoTestData() {
        let capture = ["RAYN_CAPTURE_LOCATION": "beijing", "RAYN_KEEP_CONTROLS_VISIBLE": "1"]
        XCTAssertNil(UITestWeather.requested(in: [:]))
        XCTAssertNil(UITestWeather.requested(in: capture))
        XCTAssertNil(UITestWeather.requested(in: ["RAYN_UI_TEST_WEATHER": "1"]))
        var environment = capture
        environment["RAYN_UI_TEST_SCENARIO"] = "alert"
        XCTAssertNil(UITestWeather.requested(in: environment))
        environment["RAYN_UI_TEST_WEATHER"] = "1"
        XCTAssertEqual(UITestWeather.requested(in: environment), .alert)
        environment["RAYN_CAPTURE_LOCATION"] = "unselected"
        environment["RAYN_UI_TEST_SCENARIO"] = nil
        XCTAssertEqual(UITestWeather.requested(in: environment), .standard)
    }

    func testForecastUsesLocalDaysOnBothClockChangeWeekends() async throws {
        let city = try XCTUnwrap(AppConfiguration.captureLocation(named: "new-york"))
        for (instant, count) in [("2026-03-08T16:00:00Z", 23), ("2026-11-01T17:00:00Z", 25)] {
            let now = try Date(instant, strategy: .iso8601)
            let fixture = UITestWeather(scenario: .standard, now: now)
            let update = try await fixture.coordinator.fetch(.forecast, for: city, force: false)
            guard case .forecast(let snapshot) = update else { return XCTFail("Missing forecast") }
            XCTAssertEqual(snapshot.location.id, city.id)
            XCTAssertEqual(snapshot.source, "UI TEST")
            XCTAssertEqual(snapshot.days(from: now).count, 10)
            XCTAssertEqual(snapshot.daily.first?.hours?.count, count)
            XCTAssertEqual(snapshot.daily.last?.hours?.count, 24)
            XCTAssertEqual(snapshot.hours(from: now).count, 24)
        }
    }

    func testSolarRouteIsReachableBeforeAndAfterLocalMidnight() async throws {
        let city = try XCTUnwrap(AppConfiguration.captureLocation(named: "beijing"))
        let clock = WeatherClock(timezoneIdentifier: city.timezoneIdentifier, format: .twentyFourHour)
        for hour in 0..<24 {
            let now = Date(timeIntervalSince1970: 1_786_852_800 + Double(hour * 3600))
            let snapshot = try await UITestWeather(scenario: .solar, now: now).fetchForecast(for: city)
            let strip = HomeForecast(snapshot: snapshot, at: now, clock: clock, limit: 11)
            XCTAssertEqual(strip.slots.count, 11)
            XCTAssertGreaterThanOrEqual(strip.slots.filter { $0.eventDay != nil }.count, 1)
            for slot in strip.slots where slot.eventDay != nil {
                let date = try XCTUnwrap(slot.eventDay)
                XCTAssertTrue(clock.calendar.isDate(try XCTUnwrap(slot.time), inSameDayAs: date))
                XCTAssertTrue(snapshot.daily.contains { $0.date == date })
            }
        }
    }

    func testOfflineProvidersCoverAirMarineRadarAndLongAlerts() async throws {
        let city = try XCTUnwrap(AppConfiguration.captureLocation(named: "vancouver"))
        let inland = try XCTUnwrap(AppConfiguration.captureLocation(named: "beijing"))
        let fixture = UITestWeather(scenario: .alert, now: Date(timeIntervalSince1970: 1_786_852_913))
        let air = try await fixture.fetchAirQuality(for: city)
        XCTAssertEqual(air.pollutants.count, 6)
        let readings = air.hours(from: fixture.now)
        XCTAssertEqual(readings.count, 24)
        XCTAssertTrue(readings.allSatisfy { $0.value != nil && $0.concentrations?.count == 6 })
        let marine = try await fixture.fetchMarineWeather(for: city)
        let noMarine = try await fixture.fetchMarineWeather(for: inland)
        XCTAssertNotNil(marine)
        XCTAssertNil(noMarine)
        let radar = try await fixture.fetchRadar(for: city)
        XCTAssertGreaterThan(radar.frames.count, 1)
        XCTAssertTrue(radar.frames.allSatisfy { $0.tileURLTemplate == nil && $0.tileDescriptor == nil })
        let alerts = try await fixture.fetchAlerts(for: city)
        let body = try XCTUnwrap(alerts.alerts.first?.body)
        XCTAssertGreaterThan(body.count, 2000)
        XCTAssertTrue(body.hasSuffix("END"))
        let results = try await fixture.search(query: "London")
        XCTAssertTrue(results.isEmpty)
    }

    func testUnavailableScenarioFailsWithoutFallingBackToAProvider() async throws {
        let city = try XCTUnwrap(AppConfiguration.captureLocation(named: "beijing"))
        let fixture = UITestWeather(scenario: .unavailable, now: .now)
        do {
            _ = try await fixture.coordinator.fetch(.forecast, for: city, force: true)
            XCTFail("Expected an offline failure")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .notConnectedToInternet)
        }
    }
}
#endif
