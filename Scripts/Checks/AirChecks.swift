import Foundation

extension CoreChecks {
    static func checkAirQuality() async throws {
        let city = SavedLocation(name: "Kathmandu", administrativeArea: "", country: "Nepal",
                                 latitude: 27.7172, longitude: 85.3240, timezoneIdentifier: "Asia/Kathmandu")
        func fetch(_ body: String) async throws -> AirQualitySnapshot {
            let provider = OpenMeteoAirQualityProvider(httpClient: StaticClient(data: Data(body.utf8)))
            return try await provider.fetchAirQuality(for: city)
        }

        let sample = try await fetch("""
        {
          "current":{"time":1786852800,"european_aqi":40,"pm2_5":0,"pm10":null,
                     "ozone":24,"nitrogen_dioxide":-1,"sulphur_dioxide":"?","carbon_monoxide":200.5},
          "hourly":{
            "time":[1786852800,1786856400,1786860000],
            "european_aqi":[40,null,35],
            "pm2_5":[0,null,4.5],"pm10":[7,"?",9],
            "ozone":[24,25,26],"nitrogen_dioxide":[4,3,-1],
            "sulphur_dioxide":[1,2,3],"carbon_monoxide":[200.5,210,223]
          }
        }
        """)
        try expect(sample.pollutants.map(\.key) == ["pm25", "o3", "co"] && sample.pm25 == 0,
                   "current zero is a measurement, missing and invalid pollutants stay absent")
        guard let points = sample.hourly, points.count == 3 else { throw Failed(message: "air timeline missing") }
        try expect(points[0].concentrations == ["pm25": 0, "pm10": 7, "o3": 24, "no2": 4, "so2": 1, "co": 200.5],
                   "six pollutant channels map to stable chart keys")
        try expect(points[1].value == nil && points[1].concentrations == ["o3": 25, "no2": 3, "so2": 2, "co": 210],
                   "missing AQI does not erase the other readings at this hour")
        try expect(points[2].concentrations?["pm25"] == 4.5 && points[2].concentrations?["pm10"] == 9 &&
                   points[2].concentrations?["no2"] == nil && points[2].time.timeIntervalSince(sample.updatedAt) == 7200,
                   "bad cells leave holes without shifting later readings")
        let irregular = try await fetch("""
        {
          "current":{"time":1786852800,"european_aqi":42},
          "hourly":{
            "time":[1786849200,1786860000,1786852800,null,1786854600,1786860000,1786939200,1786950000],
            "european_aqi":[3,55,42,99,65,88,90,100],
            "pm10":[1,2],"pm2_5":null,"ozone":[2,3,4,5,6,7,8,9]
          }
        }
        """)
        try expect(irregular.hourly?.map(\.value) == [42, 55, 90] &&
                   irregular.hourly?.map({ $0.time.timeIntervalSince(irregular.updatedAt) }) == [0, 7200, 86_400],
                   "duplicate, off-grid and out-of-range air readings cannot shift the source timeline")
        try expect(irregular.hourly?.map(\.concentrations) == [["o3": 4], ["o3": 3], ["o3": 8]],
                   "mismatched column is isolated from valid air forecasts")
        let rolled = irregular.hours(from: irregular.updatedAt.addingTimeInterval(3_600))
        try expect(rolled.count == 24 && rolled.first?.value == nil && rolled[1].value == 55 &&
                   rolled.last?.value == 90 && rolled.last?.concentrations?["o3"] == 8,
                   "the next air window keeps missing samples empty and draws from the extra hours")
        let current = try await fetch(#"{"current":{"time":1786852800,"european_aqi":0},"hourly":[]}"#)
        try expect(current.europeanAQI == 0 && current.hourly?.isEmpty == true,
                   "a malformed hourly block does not discard current air quality")
        let legacy = try JSONDecoder().decode(AirQualityPoint.self, from: Data(#"{"time":10,"value":21}"#.utf8))
        try expect(legacy.concentrations == nil && legacy.value == 21, "AQI-only cache remains readable")
        do {
            _ = try await fetch(#"{"current":{"time":1786852800,"european_aqi":-1}}"#)
            throw Failed(message: "negative AQI accepted")
        } catch WeatherProviderError.invalidResponse { count += 1; print("PASS invalid AQI rejected") }
        do {
            _ = try await fetch(#"{"current":{"time":1e30,"european_aqi":14}}"#)
            throw Failed(message: "out-of-range air timestamp accepted")
        } catch WeatherProviderError.invalidResponse { count += 1; print("PASS invalid air timestamp rejected") }
    }
}
