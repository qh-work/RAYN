import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct OpenMeteoMarineProvider: MarineWeatherProvider {
  private let httpClient: HTTPClient

  init(httpClient: HTTPClient = URLSessionHTTPClient()) {
    self.httpClient = httpClient
  }
  let dataAttributions: [DataAttribution] = [
    .openMeteo,
    DataAttribution(
      id: "marine-models", title: String(localized: "Marine") + " · Open-Meteo",
      detail: "E.U. Copernicus Marine Service / Météo-France · ECMWF · NOAA/NCEP · DWD",
      urlString: "https://open-meteo.com/en/docs/marine-weather-api"
    ),
  ]

  func fetchMarineWeather(for location: SavedLocation) async throws -> MarineSnapshot? {
    var components = URLComponents(string: "https://marine-api.open-meteo.com/v1/marine")
    components?.queryItems = [
      URLQueryItem(name: "latitude", value: String(location.latitude)),
      URLQueryItem(name: "longitude", value: String(location.longitude)),
      URLQueryItem(name: "timeformat", value: "unixtime"),
      URLQueryItem(name: "cell_selection", value: "sea"),
      URLQueryItem(name: "past_hours", value: "1"),
      URLQueryItem(name: "forecast_hours", value: "25"),
      URLQueryItem(
        name: "current",
        value:
          "wave_height,wave_direction,wave_period,wind_wave_height,swell_wave_height,sea_surface_temperature,ocean_current_velocity,ocean_current_direction,sea_level_height_msl"
      ),
      URLQueryItem(
        name: "hourly",
        value:
          "wave_height,wave_direction,wave_period,wind_wave_height,swell_wave_height,sea_surface_temperature,ocean_current_velocity,ocean_current_direction,sea_level_height_msl"
      ),
    ]
    guard let url = components?.url else { throw WeatherProviderError.invalidURL }
    var request = URLRequest(url: url)
    request.timeoutInterval = 12
    let data = try await httpClient.data(for: request)
    let payload = try JSONDecoder().decode(OpenMeteoMarinePayload.self, from: data)
    let fetchedAt = Date()
    let hourlyPoints = marineForecastPoints(from: payload.hourly)
    if let current = payload.current, let waveHeight = current.waveHeight, waveHeight >= 0 {
      guard let time = current.time, time > 0 else { throw WeatherProviderError.invalidResponse }
      return MarineSnapshot(
        waveHeight: waveHeight,
        waveDirection: current.waveDirection,
        wavePeriod: current.wavePeriod,
        windWaveHeight: current.windWaveHeight,
        swellWaveHeight: current.swellWaveHeight,
        updatedAt: Date(timeIntervalSince1970: time),
        fetchedAt: fetchedAt,
        seaSurfaceTemperature: current.seaSurfaceTemperature,
        oceanCurrentVelocity: current.oceanCurrentVelocity,
        oceanCurrentDirection: current.oceanCurrentDirection,
        seaLevelHeight: current.seaLevelHeight,
        hourly: hourlyPoints
      )
    }
    // Only the current or immediately preceding hour can stand in
    // for a missing observation. A future swell is never labelled current.
    if let nearest = hourlyPoints.last(where: {
      (0...3600).contains(fetchedAt.timeIntervalSince($0.time))
    }) {
      return MarineSnapshot(
        waveHeight: nearest.waveHeight,
        waveDirection: nearest.waveDirection,
        wavePeriod: nearest.wavePeriod,
        windWaveHeight: nearest.windWaveHeight,
        swellWaveHeight: nearest.swellWaveHeight,
        updatedAt: nearest.time,
        fetchedAt: fetchedAt,
        seaSurfaceTemperature: nearest.seaSurfaceTemperature,
        oceanCurrentVelocity: nearest.oceanCurrentVelocity,
        oceanCurrentDirection: nearest.oceanCurrentDirection,
        seaLevelHeight: nearest.seaLevelHeight,
        hourly: hourlyPoints
      )
    }
    return nil
  }

  private func marineForecastPoints(
    from hourly: OpenMeteoMarinePayload.Hourly?
  ) -> [MarineForecastPoint] {
    guard let hourly,
      let times = hourly.time,
      let waveHeights = hourly.waveHeight
    else { return [] }

    func value(_ values: [Double?]?, at index: Int) -> Double? {
      guard let values, values.indices.contains(index) else { return nil }
      return values[index]
    }

    var seen = Set<TimeInterval>()
    return times.indices.compactMap { index -> MarineForecastPoint? in
      guard waveHeights.indices.contains(index),
        let waveHeight = waveHeights[index], waveHeight >= 0,
        times[index] > 0, seen.insert(times[index]).inserted
      else {
        return nil
      }
      return MarineForecastPoint(
        time: Date(timeIntervalSince1970: times[index]),
        waveHeight: waveHeight,
        waveDirection: value(hourly.waveDirection, at: index),
        wavePeriod: value(hourly.wavePeriod, at: index),
        windWaveHeight: value(hourly.windWaveHeight, at: index),
        swellWaveHeight: value(hourly.swellWaveHeight, at: index),
        seaSurfaceTemperature: value(hourly.seaSurfaceTemperature, at: index),
        oceanCurrentVelocity: value(hourly.oceanCurrentVelocity, at: index),
        oceanCurrentDirection: value(hourly.oceanCurrentDirection, at: index),
        seaLevelHeight: value(hourly.seaLevelHeight, at: index)
      )
    }.sorted { $0.time < $1.time }
  }
}

private struct OpenMeteoMarinePayload: Decodable {
  var current: Current?
  var hourly: Hourly?

  struct Current: Decodable {
    var time: TimeInterval?
    var waveHeight: Double?
    var waveDirection: Double?
    var wavePeriod: Double?
    var windWaveHeight: Double?
    var swellWaveHeight: Double?
    var seaSurfaceTemperature: Double?
    var oceanCurrentVelocity: Double?
    var oceanCurrentDirection: Double?
    var seaLevelHeight: Double?

    enum CodingKeys: String, CodingKey {
      case time
      case waveHeight = "wave_height"
      case waveDirection = "wave_direction"
      case wavePeriod = "wave_period"
      case windWaveHeight = "wind_wave_height"
      case swellWaveHeight = "swell_wave_height"
      case seaSurfaceTemperature = "sea_surface_temperature"
      case oceanCurrentVelocity = "ocean_current_velocity"
      case oceanCurrentDirection = "ocean_current_direction"
      case seaLevelHeight = "sea_level_height_msl"
    }
  }

  struct Hourly: Decodable {
    var time: [TimeInterval]?
    var waveHeight: [Double?]?
    var waveDirection: [Double?]?
    var wavePeriod: [Double?]?
    var windWaveHeight: [Double?]?
    var swellWaveHeight: [Double?]?
    var seaSurfaceTemperature: [Double?]?
    var oceanCurrentVelocity: [Double?]?
    var oceanCurrentDirection: [Double?]?
    var seaLevelHeight: [Double?]?

    enum CodingKeys: String, CodingKey {
      case time
      case waveHeight = "wave_height"
      case waveDirection = "wave_direction"
      case wavePeriod = "wave_period"
      case windWaveHeight = "wind_wave_height"
      case swellWaveHeight = "swell_wave_height"
      case seaSurfaceTemperature = "sea_surface_temperature"
      case oceanCurrentVelocity = "ocean_current_velocity"
      case oceanCurrentDirection = "ocean_current_direction"
      case seaLevelHeight = "sea_level_height_msl"
    }
  }
}
