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
    includeLocalPlaces ? [.wikidata, .ror, .openMeteo, .geoNames] : [.openMeteo, .geoNames]
  }

  func search(query: String) async throws -> [SavedLocation] {
    try await suggestions(query: query).map(\.location)
  }

  func suggestions(query: String) async throws -> [LocationSuggestion] {
    try Task.checkCancellation()
    let plan = Self.searchRequest(for: query)
    guard !plan.name.isEmpty, plan.name.count <= 128 else { return [] }
    if includeLocalPlaces {
      let local = ChinaPlaceSearch.bundled.search(query)
      try Task.checkCancellation()
      if !local.isEmpty { return local.map { LocationSuggestion($0) } }
    }
    let lookup = PlaceLookup(client: httpClient, language: Self.requestLanguageCode(for: .autoupdatingCurrent))
    return try await lookup.results(for: plan.name, country: plan.countryCode, useDirectories: includeLocalPlaces)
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
      return ("Vancouver", nil)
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

/// One submitted search. All optional requests share the same time budget.
/// Place names stay within the local index whenever it can answer the query.
private struct PlaceLookup: Sendable {
  let client: HTTPClient
  let language: String
  private let deadline = Date().addingTimeInterval(12)
  private let geocoder = "https://geocoding-api.open-meteo.com/v1/"
  private let wikidata = "https://www.wikidata.org/w/api.php"

  func results(for query: String, country: String?, useDirectories: Bool) async throws -> [LocationSuggestion] {
    let lower = query.lowercased()
    let school = ["大学", "大學", "学院", "學院", "学校", "學校", "대학", "university", "college", "institute"]
    let university = school.contains(where: lower.contains) || lower.contains("universit") || lower.contains("universidad")
    // An explicit school name should never turn into an unrelated place
    // sharing its name. Do not send addresses or search operators to the directories.
    let allowed = CharacterSet.letters.union(.nonBaseCharacters).union(.init(charactersIn: " .'’&-"))
    let canSuggest = useDirectories && country == nil && query.count <= 80
      && query.unicodeScalars.allSatisfy(allowed.contains)
      && query.filter(\.isLetter).count >= (hasHan(query) ? 2 : 3)
    let term = query.count >= 4 && (query.hasPrefix("美国") || query.hasPrefix("美國"))
      ? String(query.dropFirst(2)) : query
    if canSuggest && (school.contains(where: lower.hasSuffix) || lower.hasPrefix("university of ")) {
      return try await universityCities(term, explicit: true)
    }

    var items = [("name", query), ("count", "8"), ("language", language), ("format", "json")]
    if let country { items.append(("countryCode", country)) }
    let payload: GeocodingPayload = try await fetch(geocoder + "search", items)
    // A successful empty search has a generation time but no "results".
    guard payload.error != true, payload.results != nil || payload.generationtime_ms != nil else {
      throw WeatherProviderError.invalidResponse
    }
    let rows = payload.results ?? []
    let places = rows.filter(\.isPlace)
    let direct = places.compactMap { $0.location }.map { LocationSuggestion($0) }
    guard !direct.isEmpty || (places.isEmpty && rows.allSatisfy({ $0.feature_code != nil })) else {
      throw WeatherProviderError.invalidResponse
    }
    guard canSuggest else { return direct }
    let city = ["市", "城", " city"].contains(where: lower.hasSuffix)
    let district = ["县", "縣", "郡", "区", "區", " county", " district"].contains(where: lower.hasSuffix)
    if city || district {
      guard direct.isEmpty else { return direct }
      let ids = try await wikiIDs(term, property: "P1566")
      return try await verified(ids.prefix(city ? 1 : 2).map { .place($0, district: district) })
    }

    let regional = ["州", "省", " state", " province"].first(where: lower.hasSuffix)
    let smallTown = places.first?.isTown == true && (places.first?.population ?? .max) < 50_000
    guard direct.isEmpty || university || regional != nil || smallTown || rows.first?.feature_code == "ADM1"
    else { return direct }
    do {
      let related = try await universityCities(String(term.dropLast(regional?.count ?? 0)), explicit: university)
      try Task.checkCancellation()
      let other = direct.filter { row in !related.contains { $0.location.hasSameCoordinates(as: row.location) } }
      return Array((related + other).prefix(8))
    } catch {
      try Task.checkCancellation()
      guard !direct.isEmpty else { throw error }
      return direct
    }
  }

  private func wikiIDs(_ term: String, property: String) async throws -> [String] {
    guard term.count >= 2 else { return [] }
    let hits: WikiSearch = try await fetch(wikidata, [
      ("action", "query"), ("list", "search"), ("srsearch", term + " haswbstatement:" + property),
      ("srnamespace", "0"), ("srlimit", "10"), ("uselang", "zh"), ("srprop", "snippet"),
      ("format", "json"), ("origin", "*")
    ])
    var ids: [String] = []
    for hit in hits.query.search.prefix(10) {
      let id = hit.title
      guard id.first == "Q", (2...13).contains(id.utf8.count), id.dropFirst().first != "0",
            id.utf8.dropFirst().allSatisfy({ (48...57).contains($0) }), !ids.contains(id) else { continue }
      ids.append(id)
    }
    return ids
  }

  private func universityCities(_ term: String, explicit: Bool) async throws -> [LocationSuggestion] {
    let ids = try await wikiIDs(term, property: "P6782")
    guard !ids.isEmpty else { return [] }
    async let labels = schoolLabels(ids, term: term)
    let registry: Registry = try await fetch("https://api.ror.org/v2/organizations", [
      ("query.advanced", "external_ids.all:(\(ids.joined(separator: " OR ")))"), ("filter", "types:education")
    ])
    let cities = registry.destinations(ids: ids, labels: await labels, term: term, explicit: explicit)
    return try await verified(cities.prefix(3).map(Candidate.school))
  }

  private enum Candidate: Sendable {
    case school(Destination)
    case place(String, district: Bool)
  }

  /// Preserve directory rank even if later requests finish first. Keep good
  /// results when one city fails, and distinguish a failure from no match.
  private func verified(_ candidates: [Candidate]) async throws -> [LocationSuggestion] {
    let matches = await withTaskGroup(of: (Int, LocationSuggestion?, Bool).self) { group in
      for (index, candidate) in candidates.enumerated() {
        group.addTask {
          do { return (index, try await verify(candidate), false) }
          catch { return (index, nil, true) }
        }
      }
      var found: [Int: LocationSuggestion] = [:]
      var failed = false
      for await (index, match, error) in group {
        found[index] = match
        failed = failed || error
      }
      return (found.sorted { $0.key < $1.key }.map(\.value), failed)
    }
    try Task.checkCancellation()
    guard !matches.0.isEmpty || !matches.1 else { throw WeatherProviderError.invalidResponse }
    var distinct: [LocationSuggestion] = []
    for match in matches.0 where !distinct.contains(where: { $0.location.hasSameCoordinates(as: match.location) }) {
      distinct.append(match)
    }
    return distinct
  }

  private func verify(_ candidate: Candidate) async throws -> LocationSuggestion? {
    let id: Int
    var school: Destination?
    var allowDistrict = false
    switch candidate {
    case .school(let city):
      id = city.id
      school = city
    case .place(let qid, let district):
      allowDistrict = district
      let payload: GeoClaims = try await fetch(wikidata, [
        ("action", "wbgetclaims"), ("entity", qid), ("property", "P1566"), ("format", "json"), ("origin", "*")
      ])
      guard let geonames = payload.geonamesID else { return nil }
      id = geonames
    }
    let place: GeocodedPlace = try await fetch(geocoder + "get", [("id", String(id)), ("language", language)])
    guard place.id == id, let location = place.location else { throw WeatherProviderError.invalidResponse }
    if let school {
      guard place.isTown, location.countryCode == school.country else { throw WeatherProviderError.invalidResponse }
      return LocationSuggestion(location, schools: school.schools, alternateName: school.name)
    }
    guard place.isTown || (allowDistrict && place.isPlace) else { return nil }
    return LocationSuggestion(location)
  }

  private func schoolLabels(_ ids: [String], term: String) async -> [String: String] {
    guard language == "zh" || hasHan(term) else { return [:] }
    let languages = ["zh", "zh-hans", "zh-cn", "en"]
    guard let payload: WikiLabels = try? await fetch(wikidata, [
      ("action", "wbgetentities"), ("ids", ids.joined(separator: "|")),
      ("languages", languages.joined(separator: "|")), ("props", "labels"), ("format", "json"), ("origin", "*")
    ]) else { return [:] }
    let key = folded(term)
    return payload.entities.compactMapValues { entity in
      languages.dropLast().compactMap { clean(entity.labels?[$0]?.value) }
        .min { rank($0, for: key) < rank($1, for: key) }
    }
  }

  private func fetch<Response: Decodable>(_ address: String, _ parameters: [(String, String)]) async throws -> Response {
    try Task.checkCancellation()
    var components = URLComponents(string: address)
    components?.queryItems = parameters.map { URLQueryItem(name: $0.0, value: $0.1) }
    guard let url = components?.url else { throw WeatherProviderError.invalidURL }
    let remaining = deadline.timeIntervalSinceNow
    guard remaining > 0 else { throw URLError(.timedOut) }
    var request = URLRequest(url: url, timeoutInterval: min(5, remaining))
    request.setValue("RAYN-Weather/\(AppConfiguration.marketingVersion) (https://github.com/qh-work/RAYN)",
                     forHTTPHeaderField: "User-Agent")
    let data = try await client.data(for: request)
    try Task.checkCancellation()
    return try JSONDecoder().decode(Response.self, from: data)
  }
}

private struct GeocodingPayload: Decodable {
  let results: [GeocodedPlace]?
  let error: Bool?
  let generationtime_ms: Double?
}

private struct GeocodedPlace: Decodable {
  let id: Int?
  let name: String?
  let latitude, longitude: Double?
  let timezone, country, country_code, admin1, feature_code: String?
  let population: Int?

  var isTown: Bool {
    guard let code = feature_code, code.hasPrefix("PPL") else { return false }
    return code.utf8.allSatisfy { (65...90).contains($0) || (48...57).contains($0) }
  }

  var isPlace: Bool {
    isTown || ["ADM2", "ADM3", "ADM4", "ADM5"].contains(feature_code ?? "")
  }

  var location: SavedLocation? {
    guard let latitude, (-90...90).contains(latitude), let longitude, (-180...180).contains(longitude),
          let timezone, TimeZone(identifier: timezone) != nil,
          let name = clean(name) else { return nil }
    return SavedLocation(
      name: name, administrativeArea: clean(admin1) ?? "", country: clean(country) ?? "",
      countryCode: country_code, latitude: latitude, longitude: longitude,
      timezoneIdentifier: timezone, isFavorite: false)
  }
}

private struct WikiSearch: Decodable {
  let query: Query
  struct Query: Decodable { let search: [Hit] }
  struct Hit: Decodable { let title: String }
}

private struct GeoClaims: Decodable {
  let claims: Claims
  struct Claims: Decodable { let P1566: [Claim]? }
  struct Claim: Decodable { let rank: String?; let mainsnak: Snak }
  struct Snak: Decodable { let datavalue: Value? }
  struct Value: Decodable { let value: String }

  var geonamesID: Int? {
    let active = claims.P1566?.filter { $0.rank != "deprecated" } ?? []
    let chosen = active.first { $0.rank == "preferred" } ?? active.first
    guard let value = chosen?.mainsnak.datavalue?.value, (1...10).contains(value.utf8.count),
          value.first != "0", value.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
    return Int(value)
  }
}

private struct WikiLabels: Decodable {
  let entities: [String: Entity]
  struct Entity: Decodable { let labels: [String: Label]? }
  struct Label: Decodable { let value: String }
}

private struct Destination: Sendable {
  let id: Int
  let country: String
  let name: String
  var schools: [String]
  var rank: Int
}

private struct Registry: Decodable {
  let items: [School]

  struct School: Decodable {
    let status: String?
    let types: [String]?
    let names: [Name]?
    let external_ids: [ExternalID]?
    let locations: [City]?
  }
  struct Name: Decodable { let value: String; let types: [String] }
  struct ExternalID: Decodable { let type: String; let all: [String] }
  struct City: Decodable { let geonames_id: Int?; let geonames_details: Details? }
  struct Details: Decodable { let name, country_code: String? }

  func destinations(ids: [String], labels: [String: String], term: String, explicit: Bool) -> [Destination] {
    let key = folded(term)
    var cities: [Destination] = []
    for id in ids {
      for school in items where school.status == "active" && school.types?.contains("education") == true {
        guard school.external_ids?.contains(where: { $0.type == "wikidata" && $0.all.contains(id) }) == true,
              let names = school.names,
              let display = clean(names.first(where: { $0.types.contains("ror_display") })?.value) else { continue }
        let label = labels[id] ?? display
        let spellings = [label] + names.compactMap { clean($0.value) }
        let score = spellings.map { rank($0, for: key) }.min() ?? 5
        for city in (school.locations ?? []).prefix(3) {
          guard let id = city.geonames_id, id > 0, let details = city.geonames_details,
                let name = clean(details.name),
                let country = SavedLocation.normalizedCountryCode(details.country_code) else { continue }
          cities.append(Destination(id: id, country: country, name: name, schools: [label], rank: score))
        }
      }
    }
    cities.sort { $0.rank < $1.rank }
    guard let best = cities.first?.rank else { return [] }
    var distinct: [Destination] = []
    for city in cities {
      if explicit && (best == 0 || best == 3) && city.rank != best { break }
      if best < 5 && city.rank == 5 { break }
      if let index = distinct.firstIndex(where: { $0.id == city.id }) {
        let name = city.schools[0]
        if distinct[index].country == city.country && !distinct[index].schools.contains(name) {
          distinct[index].schools.append(name)
        }
      } else {
        distinct.append(city)
      }
    }
    return distinct
  }
}

private func clean(_ value: String?) -> String? {
  guard let text = value?.trimmingCharacters(in: .whitespacesAndNewlines), (1...180).contains(text.count),
        text.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
  return text
}

private func hasHan(_ value: String) -> Bool {
  value.unicodeScalars.contains { (0x3400...0x9fff).contains($0.value) }
}

private func folded(_ text: String) -> String {
  text.precomposedStringWithCompatibilityMapping.lowercased().filter { $0.isLetter || $0.isNumber }
}

/// Prefer exact names and prefixes to hits only in a description. Allow a
/// single differing Han character for alternate transliterations.
private func rank(_ name: String, for key: String) -> Int {
  let label = folded(name)
  if label == key { return 0 }
  if label.hasPrefix(key) { return 1 }
  if label.contains(key) { return 2 }
  if key.count >= 3, hasHan(key), label.count >= key.count, zip(label, key).filter(!=).count <= 1 {
    return label.count == key.count ? 3 : 4
  }
  return 5
}
