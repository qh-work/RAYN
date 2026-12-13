import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Keep the visible 24 slots filled between polls. The source can already
// be up to two hours old at receipt, and the next check is 45 minutes later.
private let airForecastHours = 27

struct OpenMeteoAirQualityProvider: AirQualityProvider {
    private let httpClient: HTTPClient
    let dataAttributions: [DataAttribution] = [
        .openMeteo,
        DataAttribution(id: "cams-ensemble", title: "CAMS ENSEMBLE",
                        detail: String(localized: "Air Quality"),
                        urlString: "https://atmosphere.copernicus.eu/")
    ]

    init(httpClient: HTTPClient = URLSessionHTTPClient()) {
        self.httpClient = httpClient
    }

    func fetchAirQuality(for location: SavedLocation) async throws -> AirQualitySnapshot {
        guard location.hasValidCoordinates else { throw WeatherProviderError.invalidURL }
        let fields = AirField.allCases.map(\.rawValue).joined(separator: ",")
        var components = URLComponents(string: "https://air-quality-api.open-meteo.com/v1/air-quality")
        components?.queryItems = [
            URLQueryItem(name: "latitude", value: String(location.latitude)),
            URLQueryItem(name: "longitude", value: String(location.longitude)),
            URLQueryItem(name: "timeformat", value: "unixtime"),
            URLQueryItem(name: "forecast_hours", value: String(airForecastHours)),
            URLQueryItem(name: "current", value: fields),
            URLQueryItem(name: "hourly", value: fields)
        ]
        guard let url = components?.url else { throw WeatherProviderError.invalidURL }
        let request = URLRequest(url: url, timeoutInterval: 12)
        let data = try await httpClient.data(for: request)
        try Task.checkCancellation()
        let payload = try JSONDecoder().decode(AirPayload.self, from: data)
        return try payload.snapshot(received: Date())
    }
}

/// Open-Meteo's variable names stay at the provider boundary. The chart uses
/// the same pollutant keys as AirQualitySnapshot.pollutants.
private enum AirField: String, CaseIterable {
    case index = "european_aqi"
    case pm25 = "pm2_5", pm10, ozone, no2 = "nitrogen_dioxide"
    case so2 = "sulphur_dioxide", co = "carbon_monoxide"

    var key: String? {
        switch self {
        case .index: return nil
        case .pm25: return "pm25"
        case .pm10: return "pm10"
        case .ozone: return "o3"
        case .no2: return "no2"
        case .so2: return "so2"
        case .co: return "co"
        }
    }
}

/// Decode one array slot at a time. A null or malformed concentration cannot
/// shift later hours or make unrelated substances disappear.
private struct AirReading: Decodable {
    let value: Double?

    init(from decoder: Decoder) throws {
        let number = try? decoder.singleValueContainer().decode(Double.self)
        // Reject invalid magnitudes before rounding concentrations for display.
        value = number.flatMap { $0.isFinite && $0 >= 0 && Int(exactly: $0.rounded()) != nil ? $0 : nil }
    }
}

private struct AirColumn: Decodable {
    let readings: [AirReading]

    init(from decoder: Decoder) throws {
        readings = (try? decoder.singleValueContainer().decode([AirReading].self)) ?? []
    }
}

private struct AirPayload: Decodable {
    let current: [String: AirReading]
    let hourly: [String: AirColumn]?

    private enum CodingKeys: CodingKey { case current, hourly }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        current = try container.decode([String: AirReading].self, forKey: .current)
        // An unavailable hourly product still leaves a useful current reading.
        hourly = try? container.decode([String: AirColumn].self, forKey: .hourly)
    }

    func snapshot(received: Date) throws -> AirQualitySnapshot {
        func reading(_ field: AirField) -> Double? { current[field.rawValue]?.value }
        // Whole Unix seconds in calendar years through 9999, as on the web.
        guard let start = current["time"]?.value, start > 0, start < 253_402_300_800, start.rounded() == start,
              let index = reading(.index) else { throw WeatherProviderError.invalidResponse }

        return AirQualitySnapshot(
            europeanAQI: index, pm25: reading(.pm25), pm10: reading(.pm10),
            ozone: reading(.ozone), nitrogenDioxide: reading(.no2),
            sulphurDioxide: reading(.so2), carbonMonoxide: reading(.co),
            updatedAt: Date(timeIntervalSince1970: start), fetchedAt: received,
            hourly: points(startingAt: start)
        )
    }

    private func points(startingAt start: TimeInterval) -> [AirQualityPoint] {
        guard let hourly, let times = hourly["time"]?.readings else { return [] }
        // A shortened array cannot be safely paired with time. Discard only
        // that channel so the others still plot against real instants.
        let channels = hourly.mapValues(\.readings).filter { $0.value.count == times.count }
        var seen = Set<TimeInterval>()
        var result: [AirQualityPoint] = []
        let end = start + TimeInterval(airForecastHours * 3_600)
        for (i, slot) in times.enumerated() {
            guard let instant = slot.value, (start..<end).contains(instant),
                  (instant - start).truncatingRemainder(dividingBy: 3600) == 0,
                  seen.insert(instant).inserted else { continue }
            var values: [String: Double] = [:]
            for field in AirField.allCases {
                if let key = field.key { values[key] = channels[field.rawValue]?[i].value }
            }
            result.append(AirQualityPoint(
                time: Date(timeIntervalSince1970: instant),
                value: channels[AirField.index.rawValue]?[i].value,
                concentrations: values.isEmpty ? nil : values
            ))
        }
        return result.sorted { $0.time < $1.time }
    }
}
