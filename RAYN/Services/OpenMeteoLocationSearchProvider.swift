import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct OpenMeteoLocationSearchProvider: LocationSearchProvider {
  private let httpClient: HTTPClient
  private let includeLocalPlaces: Bool

  init(httpClient: HTTPClient = URLSessionHTTPClient(), includeLocalPlaces: Bool = true) {
    self.httpClient = httpClient
    self.includeLocalPlaces = includeLocalPlaces
  }

  var dataAttributions: [DataAttribution] {
    includeLocalPlaces ? [.wikidata, .openMeteo, .geoNames] : [.openMeteo, .geoNames]
  }

  func search(query: String) async throws -> [SavedLocation] {
    try Task.checkCancellation()
    let searchPlan = Self.searchRequest(for: query)
    guard !searchPlan.name.isEmpty else { return [] }
    if includeLocalPlaces {
      let local = ChinaPlaceSearch.bundled.search(query)
      try Task.checkCancellation()
      if !local.isEmpty { return local }
    }
    var components = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")
    var queryItems = [
      URLQueryItem(name: "name", value: searchPlan.name),
      URLQueryItem(name: "count", value: "8"),
      URLQueryItem(name: "language", value: Self.requestLanguageCode(for: .autoupdatingCurrent)),
      URLQueryItem(name: "format", value: "json"),
    ]
    if let countryCode = searchPlan.countryCode {
      queryItems.append(URLQueryItem(name: "countryCode", value: countryCode))
    }
    components?.queryItems = queryItems
    guard let url = components?.url else { throw WeatherProviderError.invalidURL }
    var urlRequest = URLRequest(url: url)
    urlRequest.timeoutInterval = 12
    let data = try await httpClient.data(for: urlRequest)
    try Task.checkCancellation()
    let payload = try JSONDecoder().decode(GeocodingPayload.self, from: data)
    // Open-Meteo omits "results" on a successful empty search. An error
    // body or a broken response should still offer the user a retry.
    guard payload.error != true, payload.results != nil || payload.generationtime_ms != nil else {
      throw WeatherProviderError.invalidResponse
    }
    let results = payload.results ?? []
    let locations = results.compactMap { row -> SavedLocation? in
      guard let latitude = row.latitude, (-90...90).contains(latitude),
            let longitude = row.longitude, (-180...180).contains(longitude),
            let timezone = row.timezone, TimeZone(identifier: timezone) != nil,
            let name = row.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
      return SavedLocation(
        name: name, administrativeArea: row.admin1 ?? "", country: row.country ?? "",
        countryCode: row.country_code, latitude: latitude, longitude: longitude,
        timezoneIdentifier: timezone, isFavorite: false)
    }
    guard results.isEmpty || !locations.isEmpty else { throw WeatherProviderError.invalidResponse }
    return locations
  }

  /// Open-Meteo searches globally, but a few common Chinese exonyms are not
  /// consistently resolved by its underlying place-name index. Normalize the
  /// public city name, and use a country filter for genuinely ambiguous names.
  /// This affects explicit search only; it never selects a startup city.
  static func searchRequest(for query: String) -> (name: String, countryCode: String?) {
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
    switch trimmed.lowercased() {
    case "北京", "beijing":
      return ("Beijing", "CN")
    case "上海", "shanghai":
      return ("Shanghai", "CN")
    case "深圳", "shenzhen":
      return ("Shenzhen", "CN")
    case "纽约", "紐約", "new york", "new york city", "nyc":
      return ("New York City", "US")
    case "伦敦", "倫敦", "london":
      return ("London", "GB")
    case "温哥华", "溫哥華", "vancouver":
      return ("Vancouver", "CA")
    default:
      return (trimmed, nil)
    }
  }

  static func requestLanguageCode(for locale: Locale) -> String {
    let code = locale.language.languageCode?.identifier.lowercased() ?? "en"
    if code == "zh" { return "zh" }
    return ["en", "fr", "de", "es", "it", "ja", "ko"].contains(code) ? code : "en"
  }
}

private struct GeocodingPayload: Decodable {
  var results: [ResultItem]?
  var error: Bool?
  var generationtime_ms: Double?

  struct ResultItem: Decodable {
    var name: String?
    var latitude: Double?
    var longitude: Double?
    var timezone: String?
    var country: String?
    var country_code: String?
    var admin1: String?
  }
}
