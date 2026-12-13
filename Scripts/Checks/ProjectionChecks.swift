import Foundation

extension CoreChecks {
    static func checkProjection(wire: ForecastFixture, location: SavedLocation, now: Date) async throws {
        func project(_ sample: ForecastFixture) throws -> WeatherSnapshot {
            let response = try JSONDecoder().decode(OpenMeteoForecastPayload.self, from: sample.data())
            return try OpenMeteoForecastProvider().makeSnapshot(from: response, location: location, fetchedAt: now)
        }
        func reject(_ message: String, _ change: (inout ForecastFixture) -> Void) throws {
            var candidate = wire
            change(&candidate)
            do {
                _ = try project(candidate)
                throw Failed(message: message)
            } catch is WeatherProviderError {
                try expect(true, message)
            }
        }
        let fixture = try project(wire)
        try expect(fixture.hourly.first?.time == now && fixture.hourly.count == 48,
                   "hour boundary excludes the previous forecast hour")
        try expect(fixture.current.visibility == 12 && fixture.current.rain == nil,
                   "visibility converted to km and missing optional values stay missing")
        try reject("incomplete production forecast rejected") { $0.current["temperature_2m"] = nil }
        try reject("unknown time zone rejected") { $0.zone = "Mars/Olympus" }
        try reject("truncated daily forecast rejected") { $0.daily["time"] = [Int(now.timeIntervalSince1970)] }
        try reject("probability outside physical bounds rejected") {
            $0.hourly["precipitation_probability"] = Array(repeating: 107, count: 48)
        }
        try reject("mismatched hourly vectors rejected") { $0.hourly["wind_speed_10m"] = [4, 3] }
        try reject("duplicate forecast instants rejected") {
            $0.hourly["time"] = Array(repeating: Int(now.timeIntervalSince1970), count: 48)
        }
        try reject("one missed calendar day cannot become a synthetic date") {
            $0.daily["time"] = Array(repeating: Int(now.timeIntervalSince1970), count: 10)
        }

        let fall = Int(ProviderDate.parse("2026-11-01T05:00:00Z")!.timeIntervalSince1970)
        let atDST = try project(ForecastFixture(zone: "America/New_York", epoch: fall))
        let clock = WeatherClock(timezoneIdentifier: "America/New_York", format: .twentyFourHour)
        try expect(atDST.hourly[0].time != atDST.hourly[1].time &&
            clock.time(atDST.hourly[0].time) == clock.time(atDST.hourly[1].time),
            "fall-back duplicate 01:00 labels preserve distinct instants")
        try expect(atDST.daily[1].date.timeIntervalSince(atDST.daily[0].date) == 25 * 3600,
                   "fall-back day uses local midnight")
        let spring = Int(ProviderDate.parse("2026-03-08T06:00:00Z")!.timeIntervalSince1970)
        let springDST = try project(ForecastFixture(zone: "America/New_York", epoch: spring))
        try expect(springDST.daily[1].date.timeIntervalSince(springDST.daily[0].date) == 23 * 3600,
                   "spring-forward day uses local midnight")
        try expect(springDST.days(from: springDST.daily[1].date).first?.date == springDST.daily[1].date,
                   "midnight immediately relabels the daily list")
        let airJSON = Data(#"{"current":{"time":1786852800,"european_aqi":40,"pm10":12},"hourly":{"time":[1786849200,1786852800,1786856400,1786860000],"european_aqi":[99,40,null,55]}}"#.utf8)
        let air = try await OpenMeteoAirQualityProvider(httpClient: StaticClient(data: airJSON)).fetchAirQuality(for: location)
        try expect(air.hourly?.map(\.value) == [40, nil, 55], "hourly AQI filters the past without shifting a null reading")
        try expect(air.pollutants.map(\.key) == ["pm10"], "partial pollutant response preserves real observations")
        let marineJSON = Data(#"{"current":{"time":1786852800,"wave_height":1.5},"hourly":{"time":[1786852800],"wave_height":[1.5]}}"#.utf8)
        let marine = try await OpenMeteoMarineProvider(httpClient: StaticClient(data: marineJSON)).fetchMarineWeather(for: location)
        try expect(marine?.waveHeight == 1.5 && marine?.wavePeriod == nil && marine?.hourly?.first?.waveDirection == nil,
                   "missing marine readings never become zero or a north wind")
    }
}
