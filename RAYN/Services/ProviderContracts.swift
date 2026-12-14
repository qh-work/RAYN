import Foundation

struct DataAttribution: Identifiable, Hashable, Codable {
  let id: String
  let title: String
  let detail: String
  let urlString: String
  var logoURLString: String? = nil

  static let openMeteo = DataAttribution(
    id: "open-meteo",
    title: "Open-Meteo",
    detail: String(localized: "Weather, air quality, marine conditions, and location search · CC BY 4.0"),
    urlString: "https://open-meteo.com/"
  )

  static let geoNames = DataAttribution(
    id: "geonames",
    title: "GeoNames",
    detail: "GeoNames  ·  Open-Meteo  ·  CC BY 4.0",
    urlString: "https://www.geonames.org/"
  )

  static let wikidata = DataAttribution(
    id: "wikidata",
    title: "Wikidata",
    detail: String(localized: "Place names, coordinates and university names") + "  ·  CC0",
    urlString: "https://www.wikidata.org/wiki/Wikidata:Licensing"
  )

  static let ror = DataAttribution(
    id: "ror",
    title: "Research Organization Registry (ROR)",
    detail: String(localized: "Universities and their cities") + "  ·  CC0",
    urlString: "https://ror.org/"
  )

  static let naturalEarth = DataAttribution(
    id: "natural-earth",
    title: "Natural Earth",
    detail: "Natural Earth  ·  1:10m  ·  Public Domain",
    urlString: "https://www.naturalearthdata.com/about/terms-of-use/"
  )

  static let lunar = DataAttribution(
    id: "nasa-gsfc-lro",
    title: "NASA · Goddard Space Flight Center",
    detail: "LRO / LOLA / LROC  ·  Full Moon  ·  GSFC_20171208_Archive_e000868",
    urlString: "https://images.nasa.gov/details/GSFC_20171208_Archive_e000868"
  )

  static let rainViewer = DataAttribution(
    id: "rainviewer",
    title: "RainViewer",
    detail: String(localized: "Precipitation radar maps"),
    urlString: "https://www.rainviewer.com/"
  )

  static let nws = DataAttribution(
    id: "nws", title: "NOAA / National Weather Service",
    detail: String(localized: "Official US alerts and radar"),
    urlString: "https://www.weather.gov/"
  )

  static let cma = DataAttribution(
    id: "cma-wmo", title: String(localized: "China Meteorological Administration") + " · WMO",
    detail: String(localized: "Recent official bulletins"),
    urlString: "https://severeweather.wmo.int/"
  )

  static func unique(_ items: [DataAttribution]) -> [DataAttribution] {
    var seen = Set<String>()
    return items.filter { seen.insert($0.id).inserted }
  }
}

protocol DataAttributionProviding: Sendable {
  var dataAttributions: [DataAttribution] { get }
}

protocol ForecastProvider: DataAttributionProviding {
  func fetchForecast(for location: SavedLocation) async throws -> WeatherSnapshot
}

protocol AirQualityProvider: DataAttributionProviding {
  func fetchAirQuality(for location: SavedLocation) async throws -> AirQualitySnapshot
}

protocol RadarProvider: DataAttributionProviding {
  func fetchRadar(for location: SavedLocation) async throws -> RadarSnapshot
}

protocol MarineWeatherProvider: DataAttributionProviding {
  func fetchMarineWeather(for location: SavedLocation) async throws -> MarineSnapshot?
}

/// Related names are used only while choosing a city. They never enter a
/// forecast request, a location record or a saved favorite.
struct LocationSuggestion: Identifiable, Equatable, Sendable {
  let location: SavedLocation
  let schools: [String]
  let title: String
  var id: UUID { location.id }

  init(_ location: SavedLocation, schools: [String] = [], alternateName: String? = nil) {
    self.location = location
    self.schools = schools
    if let alternateName, alternateName.localizedCaseInsensitiveCompare(location.name) != .orderedSame {
      title = location.name + "  ·  " + alternateName
    } else {
      title = location.name
    }
  }
}

protocol LocationSearchProvider: DataAttributionProviding {
  func search(query: String) async throws -> [SavedLocation]
  func suggestions(query: String) async throws -> [LocationSuggestion]
}

// Test doubles and private adapters remain source-compatible. Public adapters
// should override this metadata so the About screen can satisfy attribution
// requirements without knowing which concrete provider is in use.
extension ForecastProvider { var dataAttributions: [DataAttribution] { [] } }
extension AirQualityProvider { var dataAttributions: [DataAttribution] { [] } }
extension RadarProvider { var dataAttributions: [DataAttribution] { [] } }
extension MarineWeatherProvider { var dataAttributions: [DataAttribution] { [] } }
extension LocationSearchProvider {
  var dataAttributions: [DataAttribution] { [] }

  func suggestions(query: String) async throws -> [LocationSuggestion] {
    try await search(query: query).map { LocationSuggestion($0) }
  }
}

/// The complete external-data boundary used by a refresh operation.
///
/// A distribution can replace one provider without changing AppState,
/// RefreshCoordinator, or any view. Tests can inject the same bundle with
/// deterministic implementations while the production launch path remains
/// live-data-only.
struct WeatherProviderSuite: Sendable {
  let forecast: ForecastProvider
  let airQuality: AirQualityProvider
  let radar: RadarProvider
  let marine: MarineWeatherProvider
  let alerts: WeatherAlertProvider

  init(
    forecast: ForecastProvider,
    airQuality: AirQualityProvider,
    radar: RadarProvider,
    marine: MarineWeatherProvider,
    alerts: WeatherAlertProvider = UnsupportedAlertProvider()
  ) {
    self.forecast = forecast
    self.airQuality = airQuality
    self.radar = radar
    self.marine = marine
    self.alerts = alerts
  }

  var dataAttributions: [DataAttribution] {
    DataAttribution.unique(
      forecast.dataAttributions
        + airQuality.dataAttributions
        + radar.dataAttributions
        + marine.dataAttributions
        + alerts.dataAttributions
    )
  }
}

enum WeatherProviderError: LocalizedError {
  case invalidURL
  case invalidResponse
  case unavailable(String)

  var errorDescription: String? {
    switch self {
    case .invalidURL: return String(localized: "The weather service URL is invalid.")
    case .invalidResponse: return String(localized: "The weather service returned unrecognized data.")
    case .unavailable(let message): return message
    }
  }
}
