import XCTest
@testable import RAYN

final class WeatherGuidanceTests: XCTestCase {
    func testClothingThresholdsUseUnroundedApparentCelsius() {
        var current = WeatherSnapshot.testFixture.current
        current.temperature = 5
        let cases: [(Double, ClothingIndex)] = [
            (-12, .cold), (7.999, .cold), (8, .cool), (15.9, .cool), (16, .comfortable),
            (23.9, .comfortable), (24, .light), (28.9, .light), (29, .hot), (44, .hot)
        ]
        for (apparent, expected) in cases {
            current.feelsLike = apparent
            XCTAssertEqual(ClothingAdviceBuilder.make(from: current).index, expected, "\(apparent) °C")
        }
        current.feelsLike = .nan
        XCTAssertEqual(ClothingAdviceBuilder.make(from: current).index, .cold)
        current.temperature = .infinity
        XCTAssertEqual(ClothingAdviceBuilder.make(from: current).index, .unavailable)
    }

    func testMissingApparentTemperatureKeepsObservationAndForecast() throws {
        var fixture = ForecastFixture()
        fixture.current.removeValue(forKey: "apparent_temperature")
        fixture.current.removeValue(forKey: "visibility")
        fixture.current.removeValue(forKey: "wind_gusts_10m")
        fixture.hourly["apparent_temperature"] = [NSNull(), 11] as [Any]
        fixture.hourly["uv_index"] = [NSNull()]
        let payload = try JSONDecoder().decode(OpenMeteoForecastPayload.self, from: fixture.data())
        let value = try OpenMeteoForecastProvider().makeSnapshot(from: payload, location: WeatherSnapshot.testFixture.location)
        XCTAssertNil(value.current.feelsLike)
        XCTAssertNil(value.current.visibility)
        XCTAssertNil(value.current.windGust)
        XCTAssertTrue(WeatherAdvisoryBuilder.risks(from: value, at: value.updatedAt).isEmpty)
        XCTAssertEqual(value.current.clothingTemperature, value.current.temperature)
        XCTAssertNil(value.hourly[0].apparentTemperature)
        XCTAssertEqual(value.hourly[1].apparentTemperature, 11)
        XCTAssertNil(value.hourly[47].apparentTemperature)
        XCTAssertEqual(value.clothingAdvice(at: value.updatedAt).index, .hot)
    }

    func testClothingCombinesLayeringRainAndUVAndSuppressesUnsafeUmbrellaAdvice() {
        var value = WeatherSnapshot.testFixture
        value.current.precipitationProbability = 90
        value.current.uvIndex = nil
        value.hourly[6].uvIndex = 3
        value.current.low = 12
        value.current.high = 22
        let now = value.updatedAt
        let umbrella = String(localized: "Rain is likely. Remember an umbrella.")
        let detailed = value.clothingAdvice(at: now)
        XCTAssertTrue(detailed.detail.contains(umbrella))
        XCTAssertTrue(detailed.detail.contains(String(localized: "Wear a hat and sunscreen.")))
        XCTAssertTrue(detailed.detail.contains(String(localized: "Temperatures vary today. Dress in layers.")))
        for code in [56, 57, 66, 67, 71, 73, 75, 77, 85, 86, 95, 96, 99] {
            value.hourly[6].weatherCode = code
            XCTAssertFalse(value.clothingAdvice(at: now).detail.contains(umbrella), "WMO \(code)")
        }
        value.hourly[6].weatherCode = 0
        value.hourly[6].windGust = 60
        XCTAssertFalse(value.clothingAdvice(at: now).detail.contains(umbrella))
        value.hourly[6].windGust = nil
        value.hourly[6].windSpeed = 50
        XCTAssertFalse(value.clothingAdvice(at: now).detail.contains(umbrella))
        value.hourly[6].windSpeed = 49.99
        value.hourly[7].weatherCode = 95
        XCTAssertTrue(value.clothingAdvice(at: now).detail.contains(umbrella))
    }

    func testOnlySpecifiedCodesTriggerLocalWarnings() {
        var value = WeatherSnapshot.testFixture
        let cases = [
            95: "thunderstorm", 96: "hail", 99: "hail",
            56: "freezing-precipitation", 57: "freezing-precipitation",
            66: "freezing-precipitation", 67: "freezing-precipitation",
            65: "heavy-rain", 82: "heavy-rain", 75: "heavy-snow", 86: "heavy-snow"
        ]
        for code in 0...99 {
            value.current.weatherCode = code
            let items = WeatherAdvisoryBuilder.risks(from: value, at: value.updatedAt)
            XCTAssertEqual(items.map(\.id), cases[code].map { [$0] } ?? [], "WMO \(code)")
            XCTAssertTrue(items.allSatisfy { !$0.isOfficial && !$0.detail.isEmpty && $0.forecastTime == nil })
        }
    }

    func testRiskWindowUsesAbsoluteTimesAndEarliestOccurrence() {
        var value = WeatherSnapshot.testFixture
        let now = value.updatedAt
        value.hourly[0].weatherCode = 95
        value.hourly[1].weatherCode = 65
        value.hourly[2].weatherCode = 82
        value.hourly[3].weatherCode = 56
        value.hourly[4].windSpeed = 50
        value.hourly[5].temperature = -10
        value.hourly[6].temperature = 35
        value.hourly[6].weatherCode = 86
        value.hourly[7].weatherCode = 99
        value.hourly[7].time = now.addingTimeInterval(21_601)
        value.hourly.reverse()
        let items = WeatherAdvisoryBuilder.risks(from: value, at: now, unit: .fahrenheit)
        XCTAssertEqual(items.map(\.id), ["heavy-rain", "freezing-precipitation", "strong-wind", "cold", "heavy-snow", "heat"])
        XCTAssertEqual(items.first?.forecastTime, now.addingTimeInterval(3_600))
        XCTAssertEqual(items.last?.forecastTime, now.addingTimeInterval(21_600))
        XCTAssertTrue(items.last?.title.contains(35.0.degrees(.fahrenheit)) == true)
        XCTAssertTrue(items.allSatisfy { !$0.isOfficial })
        let later = WeatherAdvisoryBuilder.risks(from: value, at: now.addingTimeInterval(7_200))
        XCTAssertFalse(later.contains { $0.id == "heavy-rain" })
        XCTAssertTrue(later.contains { $0.id == "hail" })
    }

    func testWindVisibilityAndHeatUseObservationUnitsAndSafeOptionalInputs() {
        var value = WeatherSnapshot.testFixture
        value.current.windGust = 59.99
        value.current.windSpeed = 49.99
        value.current.temperature = 34.99
        value.current.feelsLike = 40
        value.current.visibility = 1
        value.hourly[1].visibility = 0.1
        value.hourly[1].windGust = .infinity
        value.hourly[1].temperature = .nan
        XCTAssertTrue(WeatherAdvisoryBuilder.risks(from: value, at: value.updatedAt).isEmpty)
        value.current.windGust = 60
        value.current.temperature = 35
        value.current.visibility = 0.999
        XCTAssertEqual(WeatherAdvisoryBuilder.risks(from: value, at: value.updatedAt).map(\.id),
                       ["strong-wind", "heat", "low-visibility"])
        value.current.windGust = 10
        value.current.windSpeed = 50
        value.current.temperature = -10
        value.current.visibility = -1
        XCTAssertEqual(WeatherAdvisoryBuilder.risks(from: value, at: value.updatedAt).map(\.id), ["strong-wind", "cold"])
    }

    func testOnlyFreshExplicitOfficialCheckCanShowClear() {
        var value = WeatherSnapshot.testFixture
        let now = value.updatedAt
        func status(_ offset: TimeInterval = 0, refreshing: Bool = false) -> OfficialAlertStatus {
            OfficialAlertStatus(snapshot: value, at: now.addingTimeInterval(offset), refreshing: refreshing)
        }
        XCTAssertEqual(status(), .unavailable)
        XCTAssertEqual(status(refreshing: true), .checking)
        value.alertAvailability = .unsupported
        XCTAssertEqual(status(), .unsupported)
        value.alertAvailability = .available
        XCTAssertEqual(status(), .expired)
        value.alertsCheckedAt = now
        XCTAssertEqual(status(-1), .expired)
        XCTAssertEqual(status(599), .clear)
        XCTAssertEqual(status(600), .expired)
        XCTAssertEqual(status(refreshing: true), .checking)
        value.alerts = [WeatherAlertItem(title: "Alert", issuer: "Office", startDate: now, endDate: now.addingTimeInterval(42))]
        value.current.weatherCode = 96
        XCTAssertEqual(status(), .active)
        XCTAssertEqual(WeatherAdvisoryBuilder.risks(from: value, at: now).map(\.id), ["hail"])
        XCTAssertEqual(status(42), .expired)
        value.alertAvailability = .unavailable
        XCTAssertEqual(status(), .unavailable)
        XCTAssertEqual(value.activeAlerts(at: now).count, 1)
    }

    func testNWSRejectsMissingExpiryAndMarksAnExpiredOnlyResponse() throws {
        let at = try XCTUnwrap(ProviderDate.parse("2026-07-18T09:00:00Z"))
        func parse(_ expiry: String) throws -> AlertSnapshot {
            let json = """
            {"features":[{"id":"test","properties":{"status":"Actual","messageType":"Alert",
            "effective":"2026-07-18T08:00:00Z","event":"Test"\(expiry)}}]}
            """
            return try NWSAlertProvider.parse(Data(json.utf8), at: at)
        }
        XCTAssertThrowsError(try parse(""))
        XCTAssertThrowsError(try parse(#","expires":"2026-07-18T10:00:00""#))
        let expired = try parse(#","expires":"2026-07-18T09:00:00Z""#)
        XCTAssertEqual(expired.lastAlertEndedAt, at)
        XCTAssertTrue(expired.alerts.isEmpty)
        let current = try parse(#","expires":"2026-07-18T10:00:00Z""#)
        XCTAssertEqual(current.alerts.count, 1)
        XCTAssertEqual(current.source, DataAttribution.nws.title)
        XCTAssertNil(current.lastAlertEndedAt)
    }
}
