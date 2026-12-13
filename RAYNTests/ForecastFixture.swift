import Foundation

/// A complete wire response shared by XCTest and the portable host checks.
/// Excluded from the RAYN target and never used for screenshots or runtime UI.
struct ForecastFixture {
    static let shanghaiNoon = 1_786_852_800
    var zone: String
    var current: [String: Any]
    var hourly: [String: Any]
    var daily: [String: Any]

    init(zone: String = "Asia/Shanghai", epoch: Int = shanghaiNoon, hours: Int = 48, days: Int = 10) {
        self.zone = zone
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone) ?? .gmt
        let observed = Date(timeIntervalSince1970: TimeInterval(epoch))
        let midnight = Int(calendar.startOfDay(for: observed).timeIntervalSince1970)
        let hour = epoch - epoch % 3_600
        self.current = [
            "time": epoch, "temperature_2m": 30.5, "apparent_temperature": 33,
            "relative_humidity_2m": 66, "dew_point_2m": 23.1, "cloud_cover": 64,
            "pressure_msl": 1012, "wind_speed_10m": 9, "wind_direction_10m": 212, "wind_gusts_10m": 30,
            "visibility": 12_000, "uv_index": 5, "weather_code": 61, "is_day": 1, "precipitation": 1.1
        ]
        self.hourly = [
            "time": (0..<hours).map { hour + $0 * 3600 },
            "temperature_2m": Array(repeating: 30.5, count: hours),
            "apparent_temperature": Array(repeating: 33, count: hours),
            "precipitation_probability": Array(repeating: 82, count: hours),
            "precipitation": Array(repeating: 1.1, count: hours),
            "snowfall": Array(repeating: 0, count: hours),
            "wind_speed_10m": Array(repeating: 9, count: hours),
            "wind_direction_10m": Array(repeating: 212, count: hours),
            "weather_code": Array(repeating: 61, count: hours),
            "is_day": Array(repeating: 1, count: hours)
        ]
        self.daily = [
            "time": (0..<days).map { midnight + $0 * 86_400 },
            "temperature_2m_max": Array(repeating: 31.0, count: days),
            "temperature_2m_min": Array(repeating: 24.0, count: days),
            "weather_code": Array(repeating: 61, count: days),
            "precipitation_probability_max": Array(repeating: 90, count: days),
            "precipitation_sum": Array(repeating: 4.1, count: days),
            "wind_speed_10m_max": Array(repeating: 19, count: days),
            "wind_gusts_10m_max": Array(repeating: 35, count: days)
        ]
    }

    func data() throws -> Data {
        try JSONSerialization.data(withJSONObject: ["timezone": zone, "current": current, "hourly": hourly, "daily": daily])
    }
}
