import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct OpenMeteoForecastProvider: ForecastProvider {
  private let httpClient: HTTPClient
  private let now: @Sendable () -> Date

  init(httpClient: HTTPClient = URLSessionHTTPClient(), now: @escaping @Sendable () -> Date = { Date() }) {
    self.httpClient = httpClient
    self.now = now
  }
  let dataAttributions: [DataAttribution] = [.openMeteo]

  func fetchForecast(for location: SavedLocation) async throws -> WeatherSnapshot {
    var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")
    components?.queryItems = [
      URLQueryItem(name: "latitude", value: String(location.latitude)),
      URLQueryItem(name: "longitude", value: String(location.longitude)),
      URLQueryItem(name: "timezone", value: "auto"),
      URLQueryItem(name: "timeformat", value: "unixtime"),
      URLQueryItem(name: "forecast_days", value: "10"),
      URLQueryItem(
        name: "current",
        value:
          "temperature_2m,relative_humidity_2m,apparent_temperature,dew_point_2m,is_day,precipitation,rain,snowfall,weather_code,cloud_cover,cloud_cover_low,cloud_cover_mid,cloud_cover_high,pressure_msl,wind_speed_10m,wind_direction_10m,wind_gusts_10m,visibility,uv_index"
      ),
      URLQueryItem(
        name: "hourly",
        value:
          "temperature_2m,apparent_temperature,precipitation_probability,precipitation,snowfall,weather_code,wind_speed_10m,wind_direction_10m,wind_gusts_10m,visibility,uv_index,is_day"
      ),
      URLQueryItem(
        name: "daily",
        value:
          "temperature_2m_max,temperature_2m_min,weather_code,precipitation_probability_max,precipitation_sum,wind_speed_10m_max,wind_gusts_10m_max,sunrise,sunset,moonrise,moonset,uv_index_max,daylight_duration"
      ),
    ]
    guard let url = components?.url else { throw WeatherProviderError.invalidURL }

    var request = URLRequest(url: url)
    request.timeoutInterval = 12
    request.setValue(
      "RAYN-Weather/\(AppConfiguration.marketingVersion)",
      forHTTPHeaderField: "User-Agent"
    )
    let data = try await httpClient.data(for: request)

    let payload = try JSONDecoder().decode(OpenMeteoForecastPayload.self, from: data)
    return try makeSnapshot(from: payload, location: location, fetchedAt: now())
  }

  /// Validate and project in one pass. Provider epochs are absolute instants.
  /// In particular, the two occurrences of 01:00 at the end of daylight
  /// saving time remain different forecast points and different focus IDs.
  func makeSnapshot(from payload: OpenMeteoForecastPayload, location: SavedLocation,
                    fetchedAt: Date = Date()) throws -> WeatherSnapshot {
    guard let zoneID = payload.timezone, let zone = TimeZone(identifier: zoneID),
          let current = payload.current, let timestamp = current.time, timestamp > 0,
          let hours = payload.hourly, let days = payload.daily else {
      throw WeatherProviderError.invalidResponse
    }
    let observed = Date(timeIntervalSince1970: timestamp)
    let (hourly, timeline) = try hours.forecast(from: observed)
    let daily = try days.upcoming(from: observed, zone: zone).withForecastHours(timeline, in: zone)
    guard let first = daily.first, let currentHour = hourly.first else {
      throw WeatherProviderError.invalidResponse
    }
    let conditions = try current.conditions(today: first, probability: currentHour.precipitationProbability)
    var place = location
    place.timezoneIdentifier = zoneID
    var snapshot = WeatherSnapshot(
      location: place, timezoneIdentifier: zoneID, current: conditions, hourly: hourly, daily: daily,
      airQuality: nil, radar: .unavailable, marine: nil, alerts: [], sourceAttributions: dataAttributions,
      summary: .empty, updatedAt: observed, fetchedAt: fetchedAt, source: "Open-Meteo", isOffline: false,
      theme: WeatherTheme.from(weatherCode: conditions.weatherCode, isDay: conditions.isDay,
                               precipitation: conditions.precipitation, windSpeed: conditions.windSpeed,
                               visibility: conditions.visibility ?? 100)
    )
    snapshot.summary = WeatherSummaryBuilder.make(from: snapshot, at: fetchedAt)
    return snapshot
  }
}

// A polar-night response may have no current UV observation even when the
// hourly forecast contains a real zero. Keep the two readings independent.
private func validatedUVIndex(_ value: Double?) throws -> Double? {
  guard let value else { return nil }
  guard value.isFinite, value >= 0 else { throw WeatherProviderError.invalidResponse }
  return value
}

private extension OpenMeteoForecastPayload.CurrentPayload {
  func conditions(today: DailyForecastPoint, probability: Double) throws -> CurrentConditions {
    guard let temperature, temperature.isFinite, let dewPoint,
          let relativeHumidity, (0...100).contains(relativeHumidity),
          let pressure, pressure > 0, visibility.map({ $0.isFinite && $0 >= 0 }) ?? true,
          let cloudCover, (0...100).contains(cloudCover),
          let windSpeed, windSpeed >= 0, let windDirection, (0...360).contains(windDirection),
          windGust.map({ $0.isFinite && $0 >= 0 }) ?? true,
          let precipitation, precipitation >= 0, let weatherCode, let isDay, isDay == 0 || isDay == 1 else {
      throw WeatherProviderError.invalidResponse
    }
    let apparent = apparentTemperature.flatMap { $0.isFinite ? $0 : nil }
    return CurrentConditions(
      temperature: temperature, feelsLike: apparent, high: today.high, low: today.low,
      relativeHumidity: relativeHumidity, dewPoint: dewPoint, pressure: pressure, visibility: visibility.map { $0 / 1000 },
      cloudCover: cloudCover, windSpeed: windSpeed, windDirection: windDirection, windGust: windGust,
      uvIndex: try validatedUVIndex(uvIndex), precipitationProbability: probability, precipitation: precipitation,
      weatherCode: weatherCode, isDay: isDay == 1, sunrise: today.sunrise, sunset: today.sunset,
      rain: rain, snowfall: snowfall, cloudCoverLow: cloudCoverLow, cloudCoverMid: cloudCoverMid,
      cloudCoverHigh: cloudCoverHigh, daylightDuration: today.daylightDuration,
      moonrise: today.moonrise, moonset: today.moonset
    )
  }
}

private extension OpenMeteoForecastPayload.HourlyPayload {
  /// The rolling forecast is required and contiguous. Other hours are an
  /// enhancement to the day chart. Never let a missing value late in the
  /// forecast erase a valid current observation and two-day outlook.
  func forecast(from date: Date) throws -> (rolling: [HourlyForecastPoint], timeline: [HourlyForecastPoint]) {
    guard let time, let temperature, let precipitationProbability,
          let precipitation, let snowfall, let windSpeed, let windDirection, let weatherCode, let isDay else {
      throw WeatherProviderError.invalidResponse
    }
    let lengths: [Int] = [
      temperature.count, precipitationProbability.count,
      precipitation.count, snowfall.count, windSpeed.count, windDirection.count, weatherCode.count, isDay.count
    ]
    let observed = date.timeIntervalSince1970
    guard lengths.allSatisfy({ $0 == time.count }),
          let start = time.firstIndex(where: { $0 > observed - 3600 }),
          time[start] <= observed, time.count - start >= 24 else {
      throw WeatherProviderError.invalidResponse
    }
    let required = start..<min(start + 48, time.count)
    var rolling: [HourlyForecastPoint] = []
    var timeline: [HourlyForecastPoint] = []
    rolling.reserveCapacity(required.count)
    timeline.reserveCapacity(min(260, time.count))
    for index in max(0, start - 26)..<min(time.count, start + 241) {
      let offset = time[index] - time[start]
      // Preserve gaps outside the required rolling window. Inside it, a
      // duplicate or shifted timestamp is not a valid 24/48-hour forecast.
      guard offset.isFinite, offset.truncatingRemainder(dividingBy: 3600) == 0,
            (-26 * 3600.0 ... 241 * 3600.0).contains(offset),
            !required.contains(index) || offset == Double(index - start) * 3600,
            let temp = temperature[index], temp.isFinite,
            let probability = precipitationProbability[index], (0...100).contains(probability),
            let amount = precipitation[index], amount >= 0,
            let snow = snowfall[index], snow >= 0,
            let speed = windSpeed[index], speed >= 0, let direction = windDirection[index],
            (0...360).contains(direction), let code = weatherCode[index], (0...99).contains(code),
            let daylight = isDay[index], daylight == 0 || daylight == 1 else {
        if required.contains(index) { throw WeatherProviderError.invalidResponse }
        continue
      }
      let feels: Double? = apparentTemperature?[safe: index] ?? nil
      let visibilityMeters: Double? = visibility?[safe: index] ?? nil
      let uv: Double? = uvIndex?[safe: index] ?? nil
      let gust: Double? = windGust?[safe: index] ?? nil
      let point = HourlyForecastPoint(
        time: Date(timeIntervalSince1970: time[index]), temperature: temp,
        apparentTemperature: feels.flatMap { $0.isFinite ? $0 : nil },
        precipitationProbability: probability, precipitation: amount, snowfall: snow, windSpeed: speed,
        windDirection: direction, weatherCode: code, isDay: daylight == 1,
        windGust: gust.flatMap { $0 >= 0 ? $0 : nil },
        visibility: visibilityMeters.flatMap { $0 >= 0 ? $0 / 1000 : nil },
        uvIndex: required.contains(index) ? try validatedUVIndex(uv) : try? validatedUVIndex(uv)
      )
      if required.contains(index) { rolling.append(point) }
      timeline.append(point)
    }
    return (rolling, timeline)
  }
}

private extension OpenMeteoForecastPayload.DailyPayload {
  func upcoming(from observed: Date, zone: TimeZone) throws -> [DailyForecastPoint] {
    guard let time, let temperatureMax, let temperatureMin, let weatherCode, let precipitationProbabilityMax,
          let precipitationSum, let windSpeedMax, let windGustMax,
          [time.count, temperatureMax.count, temperatureMin.count, weatherCode.count, precipitationProbabilityMax.count,
           precipitationSum.count, windSpeedMax.count, windGustMax.count].allSatisfy({ $0 >= 10 }) else {
      throw WeatherProviderError.invalidResponse
    }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    let midnight = calendar.startOfDay(for: observed)
    func event(_ values: [TimeInterval?]?, at index: Int) -> Date? {
      guard let seconds = values?[safe: index] ?? nil, seconds > 0 else { return nil }
      return Date(timeIntervalSince1970: seconds)
    }
    var result: [DailyForecastPoint] = []
    for index in 0..<10 {
      // Some Open-Meteo grids align day epochs to the *current* UTC offset
      // across DST. Match the local calendar day via its middle, then use
      // local midnight as its stable identity. Never invent a missing day.
      let middle = Date(timeIntervalSince1970: time[index] + 43_200)
      guard let date = calendar.date(byAdding: .day, value: index, to: midnight),
            calendar.isDate(date, inSameDayAs: middle), temperatureMax[index] >= temperatureMin[index],
            (0...100).contains(precipitationProbabilityMax[index]), precipitationSum[index] >= 0,
            windSpeedMax[index] >= 0, windGustMax[index] >= 0 else {
        throw WeatherProviderError.invalidResponse
      }
      let duration = daylightDuration?[safe: index] ?? nil
      if let duration, !(0...86_400).contains(duration) { throw WeatherProviderError.invalidResponse }
      // Open-Meteo uses midnight at one or both ends of a polar day as
      // placeholders. Preserve the measured duration and real lunar events.
      let noSolarEvents = duration == 0 || duration == 86_400
      result.append(DailyForecastPoint(
        date: date, high: temperatureMax[index], low: temperatureMin[index], weatherCode: weatherCode[index],
        precipitationProbability: precipitationProbabilityMax[index], precipitation: precipitationSum[index],
        windSpeed: windSpeedMax[index], windGust: windGustMax[index],
        sunrise: noSolarEvents ? nil : event(sunrise, at: index),
        sunset: noSolarEvents ? nil : event(sunset, at: index),
        uvIndex: try validatedUVIndex(uvIndexMax?[safe: index] ?? nil), daylightDuration: duration,
        moonrise: event(moonrise, at: index), moonset: event(moonset, at: index)
      ))
    }
    return result
  }
}

struct OpenMeteoForecastPayload: Decodable {
  var timezone: String?
  var current: CurrentPayload?
  var hourly: HourlyPayload?
  var daily: DailyPayload?

  struct CurrentPayload: Decodable {
    var time: TimeInterval?
    var temperature: Double?
    var relativeHumidity: Double?
    var apparentTemperature: Double?
    var dewPoint: Double?
    var isDay: Int?
    var precipitation: Double?
    var weatherCode: Int?
    var cloudCover: Double?
    var pressure: Double?
    var windSpeed: Double?
    var windDirection: Double?
    var windGust: Double?
    var visibility: Double?
    var uvIndex: Double?
    var rain: Double?
    var snowfall: Double?
    var cloudCoverLow: Double?
    var cloudCoverMid: Double?
    var cloudCoverHigh: Double?

    enum CodingKeys: String, CodingKey {
      case time
      case temperature = "temperature_2m"
      case relativeHumidity = "relative_humidity_2m"
      case apparentTemperature = "apparent_temperature"
      case dewPoint = "dew_point_2m"
      case isDay = "is_day"
      case precipitation
      case rain
      case snowfall
      case weatherCode = "weather_code"
      case cloudCover = "cloud_cover"
      case cloudCoverLow = "cloud_cover_low"
      case cloudCoverMid = "cloud_cover_mid"
      case cloudCoverHigh = "cloud_cover_high"
      case pressure = "pressure_msl"
      case windSpeed = "wind_speed_10m"
      case windDirection = "wind_direction_10m"
      case windGust = "wind_gusts_10m"
      case visibility
      case uvIndex = "uv_index"
    }
  }

  struct HourlyPayload: Decodable {
    var time: [TimeInterval]?
    var temperature: [Double?]?
    var apparentTemperature: [Double?]?
    var precipitationProbability: [Double?]?
    var precipitation: [Double?]?
    var snowfall: [Double?]?
    var weatherCode: [Int?]?
    var windSpeed: [Double?]?
    var windDirection: [Double?]?
    var windGust: [Double?]?
    var visibility: [Double?]?
    var uvIndex: [Double?]?
    var isDay: [Int?]?

    enum CodingKeys: String, CodingKey {
      case time
      case temperature = "temperature_2m"
      case apparentTemperature = "apparent_temperature"
      case precipitationProbability = "precipitation_probability"
      case precipitation
      case snowfall
      case weatherCode = "weather_code"
      case windSpeed = "wind_speed_10m"
      case windDirection = "wind_direction_10m"
      case windGust = "wind_gusts_10m"
      case visibility
      case uvIndex = "uv_index"
      case isDay = "is_day"
    }
  }

  struct DailyPayload: Decodable {
    var time: [TimeInterval]?
    var temperatureMax: [Double]?
    var temperatureMin: [Double]?
    var weatherCode: [Int]?
    var precipitationProbabilityMax: [Double]?
    var precipitationSum: [Double]?
    var windSpeedMax: [Double]?
    var windGustMax: [Double]?
    var sunrise: [TimeInterval?]?
    var sunset: [TimeInterval?]?
    var moonrise: [TimeInterval?]?
    var moonset: [TimeInterval?]?
    // Polar regions and lunar edge cases legitimately return null entries.
    // Decode points independently so one absent event cannot discard the
    // complete live forecast response.
    var uvIndexMax: [Double?]?
    var daylightDuration: [Double?]?

    enum CodingKeys: String, CodingKey {
      case time
      case temperatureMax = "temperature_2m_max"
      case temperatureMin = "temperature_2m_min"
      case weatherCode = "weather_code"
      case precipitationProbabilityMax = "precipitation_probability_max"
      case precipitationSum = "precipitation_sum"
      case windSpeedMax = "wind_speed_10m_max"
      case windGustMax = "wind_gusts_10m_max"
      case sunrise
      case sunset
      case moonrise
      case moonset
      case uvIndexMax = "uv_index_max"
      case daylightDuration = "daylight_duration"
    }
  }
}
