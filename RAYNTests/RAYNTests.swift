import XCTest
import Observation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

@testable import RAYN

extension SavedLocation {
  fileprivate static let beijing = SavedLocation(
    name: "北京",
    administrativeArea: "北京市",
    country: "中国",
    latitude: 39.9042,
    longitude: 116.4074,
    timezoneIdentifier: "Asia/Shanghai"
  )
}

final class RAYNTests: XCTestCase {
  func testPublicNameExplainsTheProductWithoutRenamingInternalTargets() {
    XCTAssertEqual(AppConfiguration.displayName, "RAYN Weather")
    XCTAssertEqual(AppConfiguration.productName, "RAYN")
    #if os(tvOS)
    XCTAssertEqual(
      Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String,
      AppConfiguration.displayName
    )
    #endif
  }

  func testPublicCitySearchAliasesAreUnambiguous() {
    let newYork = OpenMeteoLocationSearchProvider.searchRequest(for: "纽约")
    XCTAssertEqual(newYork.name, "New York City")
    XCTAssertEqual(newYork.countryCode, "US")

    let london = OpenMeteoLocationSearchProvider.searchRequest(for: "伦敦")
    XCTAssertEqual(london.name, "London")
    XCTAssertEqual(london.countryCode, "GB")

    let vancouver = OpenMeteoLocationSearchProvider.searchRequest(for: "温哥华")
    XCTAssertEqual(vancouver.name, "Vancouver")
    XCTAssertNil(vancouver.countryCode)
  }

  func testPublicCaptureLocationsContainNoPrivateAddress() {
    #if DEBUG
    let names = ["beijing", "shanghai", "new-york", "shenzhen", "london", "vancouver"]
    let locations = names.compactMap(AppConfiguration.captureLocation(named:))
    XCTAssertEqual(locations.count, names.count)
    XCTAssertEqual(locations.first?.name, String(localized: "Beijing"))
    XCTAssertEqual(locations[2].timezoneIdentifier, "America/New_York")
    XCTAssertNil(AppConfiguration.captureLocation(named: "private-location"))
    #endif
  }

  func testWeatherCodeMapping() {
    XCTAssertEqual(WeatherCodeMapper.description(for: 0, isDay: true), String(localized: "Clear"))
    XCTAssertEqual(
      WeatherCodeMapper.description(for: 95, isDay: true), String(localized: "Thunderstorm"))
    XCTAssertEqual(WeatherCodeMapper.symbol(for: 73, isDay: true), "cloud.snow.fill")
  }

  func testThemeMappingDistinguishesDayAndNight() {
    XCTAssertEqual(
      WeatherTheme.from(weatherCode: 0, isDay: true, precipitation: 0, windSpeed: 4), .clearDay)
    XCTAssertEqual(
      WeatherTheme.from(weatherCode: 0, isDay: false, precipitation: 0, windSpeed: 4), .clearNight)
    XCTAssertEqual(
      WeatherTheme.from(weatherCode: 95, isDay: true, precipitation: 3, windSpeed: 24), .storm)
  }

  func testWeatherThemeCoversDistinctForecastConditionFamilies() {
    XCTAssertEqual(
      WeatherTheme.from(weatherCode: 3, isDay: true, precipitation: 0, windSpeed: 4), .overcast)
    XCTAssertEqual(
      WeatherTheme.from(weatherCode: 45, isDay: true, precipitation: 0, windSpeed: 4), .fog)
    XCTAssertEqual(
      WeatherTheme.from(weatherCode: 51, isDay: true, precipitation: 0, windSpeed: 4), .drizzle)
    XCTAssertEqual(
      WeatherTheme.from(weatherCode: 66, isDay: true, precipitation: 0, windSpeed: 4), .freezingRain
    )
    XCTAssertEqual(
      WeatherTheme.from(weatherCode: 80, isDay: true, precipitation: 0, windSpeed: 4), .showers)
    XCTAssertEqual(
      WeatherTheme.from(weatherCode: 73, isDay: true, precipitation: 0, windSpeed: 4), .snow)
    XCTAssertEqual(
      WeatherTheme.from(weatherCode: 96, isDay: true, precipitation: 0, windSpeed: 4), .hail)
    XCTAssertEqual(
      WeatherTheme.from(weatherCode: 0, isDay: true, precipitation: 0, windSpeed: 4, visibility: 2),
      .haze)
  }

  func testWeatherThemePreservesSnowAndDoesNotInventHail() {
    XCTAssertEqual(
      WeatherTheme.from(weatherCode: 85, isDay: true, precipitation: 4, windSpeed: 42), .snow)
    XCTAssertFalse(WeatherTheme.storm.hasHail)
  }

  func testTemperatureConversion() {
    XCTAssertEqual(0.0.formattedTemperature(unit: .celsius), "0")
    XCTAssertEqual(0.0.formattedTemperature(unit: .fahrenheit), "32")
    XCTAssertEqual(25.0.formattedTemperature(unit: .fahrenheit), "77")
  }

  func testSummaryRuleDetectsRainAndTemperatureRange() {
    var snapshot = WeatherSnapshot.testFixture
    snapshot.current.high = 32
    snapshot.current.low = 21
    var drySnapshot = snapshot
    drySnapshot.hourly = drySnapshot.hourly.map {
      var point = $0
      point.precipitationProbability = 0
      return point
    }
    snapshot.hourly[3].precipitationProbability = 86
    snapshot.summary = WeatherSummaryBuilder.make(from: snapshot, at: snapshot.updatedAt)
    let drySummary = WeatherSummaryBuilder.make(from: drySnapshot, at: drySnapshot.updatedAt)
    XCTAssertNotEqual(snapshot.summary.headline, drySummary.headline)
    XCTAssertGreaterThan(snapshot.summary.insights.count, drySummary.insights.count)
  }

  func testSolarPositionAddsDaylightGeometryAndGoldenHours() throws {
    let formatter = ISO8601DateFormatter()
    let midday = try XCTUnwrap(formatter.date(from: "2026-03-20T04:00:00Z"))
    let middayInfo = SolarPositionCalculator.info(at: midday, location: .beijing)

    XCTAssertGreaterThan(middayInfo.elevation, 30)
    XCTAssertLessThan(middayInfo.elevation, 90)
    XCTAssertGreaterThan(middayInfo.azimuth, 120)
    XCTAssertLessThan(middayInfo.azimuth, 240)

    let nearSunrise = try XCTUnwrap(formatter.date(from: "2026-08-16T21:27:00Z"))
    let sunriseInfo = SolarPositionCalculator.info(at: nearSunrise, location: .beijing)
    XCTAssertLessThan(abs(sunriseInfo.elevation), 5)
    XCTAssertGreaterThan(sunriseInfo.azimuth, 30)
    XCTAssertLessThan(sunriseInfo.azimuth, 120)
    XCTAssertNotNil(sunriseInfo.morningGoldenHourStart)
    XCTAssertNotNil(sunriseInfo.morningGoldenHourEnd)
    XCTAssertNotNil(sunriseInfo.eveningGoldenHourStart)
    XCTAssertNotNil(sunriseInfo.eveningGoldenHourEnd)
  }

  func testWeatherAdvisoryBuilderSurfacesLiveConditionNotices() {
    var snapshot = WeatherSnapshot.testFixture
    snapshot.current.weatherCode = 95
    let stormAdvisories = WeatherAdvisoryBuilder.make(from: snapshot)
    XCTAssertTrue(stormAdvisories.contains { $0.id == "thunderstorm" && $0.level == .warning })
    XCTAssertTrue(stormAdvisories.contains { !$0.isOfficial })

    snapshot.current.weatherCode = 2
    snapshot.current.windGust = 72
    snapshot.hourly = []
    let windAdvisories = WeatherAdvisoryBuilder.make(from: snapshot)
    XCTAssertTrue(windAdvisories.contains { $0.id == "strong-wind" && $0.level == .caution })
  }

  func testWeatherAdvisoryBuilderKeepsOfficialAlertDistinct() {
    var snapshot = WeatherSnapshot.testFixture
    snapshot.alerts = [
      WeatherAlertItem(
        title: "Official test alert",
        issuer: "Test issuer",
        startDate: snapshot.updatedAt,
        endDate: snapshot.updatedAt.addingTimeInterval(3_600)
      )
    ]

    let advisories = WeatherAdvisoryBuilder.make(from: snapshot, at: snapshot.updatedAt)
    XCTAssertTrue(advisories.contains { $0.isOfficial && $0.id.hasPrefix("official-") })
  }

  func testAQILevelsAndAdvice() {
    var air = WeatherSnapshot.testFixture.airQuality!
    air.europeanAQI = 18
    XCTAssertEqual(air.level, String(localized: "Excellent"))
    XCTAssertEqual(
      air.advice,
      String(localized: "Air quality is suitable for outdoor activities. Sensitive groups can adjust as needed."))
    air.europeanAQI = 92
    XCTAssertEqual(air.level, String(localized: "Very Poor"))
  }

  func testOptionalFieldsSurviveRoundTrip() throws {
    var snapshot = WeatherSnapshot.testFixture
    snapshot.fetchedAt = snapshot.updatedAt.addingTimeInterval(45)
    snapshot.airQuality?.fetchedAt = snapshot.updatedAt.addingTimeInterval(46)
    snapshot.marine?.fetchedAt = snapshot.updatedAt.addingTimeInterval(47)
    snapshot.marine = nil
    snapshot.airQuality = nil
    snapshot.radar = .unavailable
    let encoded = try JSONEncoder().encode(snapshot)
    let decoded = try JSONDecoder().decode(WeatherSnapshot.self, from: encoded)
    XCTAssertNil(decoded.marine)
    XCTAssertNil(decoded.airQuality)
    XCTAssertEqual(decoded.fetchedAt, snapshot.fetchedAt)
    XCTAssertFalse(decoded.radar.isAvailable)
  }

  func testRadarFrameSupportsProviderTileTemplatesAndLegacyDecoding() throws {
    let frame = RadarFrame(
      timestamp: 1_755_000_000,
      tilePath: "/v2/radar/1755000000",
      tileURLTemplate: "https://example.test/{z}/{x}/{y}.png",
      source: "test",
      isForecast: true
    )
    let encoded = try JSONEncoder().encode(frame)
    let decoded = try JSONDecoder().decode(RadarFrame.self, from: encoded)
    XCTAssertEqual(decoded.tileURLTemplate, frame.tileURLTemplate)
    XCTAssertTrue(decoded.isForecast)

    let legacy = Data(#"{"timestamp":1755000000,"tilePath":null,"source":"test"}"#.utf8)
    let legacyFrame = try JSONDecoder().decode(RadarFrame.self, from: legacy)
    XCTAssertFalse(legacyFrame.isForecast)
  }

  func testForecastHoursBelongToTheSelectedCivilDayAcrossBothClockChanges() throws {
    let zone = "America/New_York"
    let clock = WeatherClock(timezoneIdentifier: zone, format: .twentyFourHour)
    for (timestamp, count) in [("2026-03-08T05:00:00Z", 23), ("2026-11-01T04:00:00Z", 25)] {
      let date = try XCTUnwrap(ISO8601DateFormatter().date(from: timestamp))
      let wire = ForecastFixture(zone: zone, epoch: Int(date.timeIntervalSince1970), hours: 241)
      let payload = try JSONDecoder().decode(OpenMeteoForecastPayload.self, from: wire.data())
      let snapshot = try OpenMeteoForecastProvider().makeSnapshot(from: payload, location: .beijing)
      let today = try XCTUnwrap(snapshot.daily.first?.hours)
      XCTAssertEqual(today.count, count)
      XCTAssertEqual(snapshot.hourly.count, 48)
      XCTAssertEqual(snapshot.daily.last?.hours?.count, 24)
      XCTAssertEqual(Set(today.map(\.time)).count, count)
      XCTAssertEqual(snapshot.daily[1].hours?.first?.time, snapshot.daily[1].date)
      for day in snapshot.daily {
        let readings = try XCTUnwrap(day.hours)
        XCTAssertTrue(readings.allSatisfy { clock.calendar.isDate(day.date, inSameDayAs: $0.time) })
      }
      if count == 25 {
        XCTAssertEqual(clock.time(today[1].time), clock.time(today[2].time))
        XCTAssertNotEqual(clock.spokenTime(today[1].time), clock.spokenTime(today[2].time))
      }
    }
  }

  func testDayForecastKeepsPastHoursAndOmitsBrokenOptionalPoints() throws {
    let noon = ForecastFixture.shanghaiNoon
    var wire = ForecastFixture(epoch: noon, hours: 240)
    wire.hourly["time"] = (0..<240).map { noon + ($0 - 12) * 3600 }
    var temperatures = Array<Double?>(repeating: 19, count: 240)
    temperatures[171] = nil
    wire.hourly["temperature_2m"] = temperatures
    let payload = try JSONDecoder().decode(OpenMeteoForecastPayload.self, from: wire.data())
    let snapshot = try OpenMeteoForecastProvider().makeSnapshot(from: payload, location: .beijing)
    XCTAssertEqual(snapshot.daily[0].hours?.count, 24)
    XCTAssertEqual(snapshot.hourly.first?.time, snapshot.updatedAt)
    let later = try XCTUnwrap(snapshot.daily[7].hours)
    XCTAssertEqual(later.count, 23)
    XCTAssertEqual(later[3].time.timeIntervalSince(later[2].time), 7200)
    XCTAssertEqual(snapshot.daily[9].hours?.count, 24)
    let data = try JSONEncoder().encode(snapshot.daily[7])
    XCTAssertEqual(try JSONDecoder().decode(DailyForecastPoint.self, from: data).hours, later)
    temperatures[12] = nil
    wire.hourly["temperature_2m"] = temperatures
    let broken = try JSONDecoder().decode(OpenMeteoForecastPayload.self, from: wire.data())
    XCTAssertThrowsError(try OpenMeteoForecastProvider().makeSnapshot(from: broken, location: .beijing))
  }

  func testAnOlderDayCanStillDecodeWithoutAnyHourlySeries() throws {
    let data = try ForecastFixture().data()
    let payload = try JSONDecoder().decode(OpenMeteoForecastPayload.self, from: data)
    var day = try OpenMeteoForecastProvider().makeSnapshot(from: payload, location: .beijing).daily[0]
    day.hours = nil
    let encoded = try JSONEncoder().encode(day)
    let decoded = try JSONDecoder().decode(DailyForecastPoint.self, from: encoded)
    XCTAssertNil(decoded.hours)
    XCTAssertEqual(day, decoded)
  }

  func testOpenMeteoJSONParsingWithMissingOptionalFields() throws {
    let payload = try JSONDecoder().decode(OpenMeteoForecastPayload.self, from: ForecastFixture().data())
    let snapshot = try OpenMeteoForecastProvider().makeSnapshot(from: payload, location: .beijing)
    XCTAssertNil(snapshot.current.moonrise)
    XCTAssertNil(snapshot.current.cloudCoverLow)
    XCTAssertEqual(snapshot.current.temperature, 30.5)
    XCTAssertEqual(snapshot.current.weatherCode, 61)
    XCTAssertEqual(snapshot.hourly.count, 48)
    XCTAssertEqual(snapshot.daily.count, 10)
    XCTAssertEqual(
      snapshot.updatedAt,
      WeatherDateParser.date(from: "2026-08-16T12:00", timezone: TimeZone(identifier: "Asia/Shanghai")!)
    )
    XCTAssertNotNil(snapshot.fetchedAt)
  }

  func testWeatherDateParserAcceptsOpenMeteoDailyDate() {
    let timezone = TimeZone(identifier: "America/New_York")!
    let date = WeatherDateParser.date(from: "2026-09-01", timezone: timezone)
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timezone

    XCTAssertNotNil(date)
    XCTAssertEqual(date.map { calendar.component(.year, from: $0) }, 2026)
    XCTAssertEqual(date.map { calendar.component(.month, from: $0) }, 9)
    XCTAssertEqual(date.map { calendar.component(.day, from: $0) }, 1)
  }

  func testOpenMeteoFieldsAndCurrentProbabilityAreMapped() throws {
    var fixture = ForecastFixture()
    fixture.current["cloud_cover_low"] = 20
    fixture.current["cloud_cover_mid"] = 55
    fixture.current["cloud_cover_high"] = 80
    fixture.hourly["wind_gusts_10m"] = [35]
    fixture.hourly["visibility"] = [12_000]
    fixture.hourly["uv_index"] = [5.2]
    fixture.daily["daylight_duration"] = [45_000]
    fixture.daily["moonrise"] = [ForecastFixture.shanghaiNoon + (7 * 60 + 42) * 60]
    fixture.daily["moonset"] = [ForecastFixture.shanghaiNoon + (17 * 60 + 11) * 60]
    let payload = try JSONDecoder().decode(OpenMeteoForecastPayload.self, from: fixture.data())
    let snapshot = try OpenMeteoForecastProvider().makeSnapshot(from: payload, location: .beijing)
    XCTAssertEqual(snapshot.current.dewPoint, 23.1)
    XCTAssertEqual(snapshot.current.cloudCoverLow, 20)
    XCTAssertEqual(snapshot.current.cloudCoverMid, 55)
    XCTAssertEqual(snapshot.current.cloudCoverHigh, 80)
    XCTAssertEqual(snapshot.current.precipitationProbability, 82)
    XCTAssertEqual(snapshot.current.daylightDuration, 45000)
    XCTAssertEqual(
      snapshot.current.moonrise,
      WeatherDateParser.date(
        from: "2026-08-16T19:42",
        timezone: TimeZone(identifier: "Asia/Shanghai")!
      )
    )
    XCTAssertEqual(
      snapshot.current.moonset,
      WeatherDateParser.date(
        from: "2026-08-17T05:11",
        timezone: TimeZone(identifier: "Asia/Shanghai")!
      )
    )
    XCTAssertEqual(snapshot.hourly.first?.windGust, 35)
    XCTAssertEqual(snapshot.hourly.first?.visibility, 12)
    XCTAssertEqual(snapshot.hourly.first?.uvIndex, 5.2)
  }

  func testAirQualityProviderKeepsSourceTimeAndReceiptTime() async throws {
    let json = #"{"timezone":"Asia/Shanghai","current":{"time":1786852800,"european_aqi":32,"pm2_5":18,"pm10":42,"ozone":96,"nitrogen_dioxide":22,"sulphur_dioxide":6,"carbon_monoxide":310},"hourly":{"time":[1786852800],"european_aqi":[32]}}"#
    let sourceDate = try XCTUnwrap(
      WeatherDateParser.date(from: "2026-08-16T12:00", timezone: TimeZone(identifier: "Asia/Shanghai")!)
    )
    let before = Date()
    let snapshot = try await OpenMeteoAirQualityProvider(
      httpClient: StaticHTTPClient(response: Data(json.utf8))
    ).fetchAirQuality(for: .beijing)
    let after = Date()

    XCTAssertEqual(snapshot.updatedAt, sourceDate)
    XCTAssertNotNil(snapshot.fetchedAt)
    XCTAssertGreaterThanOrEqual(snapshot.fetchedAt!, before)
    XCTAssertLessThanOrEqual(snapshot.fetchedAt!, after)
  }

  func testMarineProviderKeepsSourceTimeAndReceiptTime() async throws {
    let json = #"{"timezone":"Asia/Shanghai","current":{"time":1786852800,"wave_height":0.8},"hourly":{"time":[1786852800],"wave_height":[0.8]}}"#
    let sourceDate = try XCTUnwrap(
      WeatherDateParser.date(from: "2026-08-16T12:00", timezone: TimeZone(identifier: "Asia/Shanghai")!)
    )
    let before = Date()
    let result = try await OpenMeteoMarineProvider(
      httpClient: StaticHTTPClient(response: Data(json.utf8))
    ).fetchMarineWeather(for: .beijing)
    let snapshot = try XCTUnwrap(
      result
    )
    let after = Date()

    XCTAssertEqual(snapshot.updatedAt, sourceDate)
    XCTAssertNotNil(snapshot.fetchedAt)
    XCTAssertGreaterThanOrEqual(snapshot.fetchedAt!, before)
    XCTAssertLessThanOrEqual(snapshot.fetchedAt!, after)
  }

  func testForecastProviderKeepsAllTenDailyPoints() throws {
    let wire = try ForecastFixture(days: 11).data()
    let payload = try JSONDecoder().decode(OpenMeteoForecastPayload.self, from: wire)
    let snapshot = try OpenMeteoForecastProvider().makeSnapshot(from: payload, location: .beijing)
    XCTAssertEqual(snapshot.daily.count, 10)
    XCTAssertEqual(snapshot.daily.first?.high, 31)
    XCTAssertEqual(snapshot.daily.last?.low, 24)
  }

  @MainActor
  func testRefreshCoordinatorDoesNotReturnFallbackWhenNetworkFails() async {
    let coordinator = RefreshCoordinator(providers: WeatherProviderSuite(
      forecast: FailingForecastProvider(), airQuality: FailingAirQualityProvider(),
      radar: FailingRadarProvider(), marine: FailingMarineProvider()
    ))
    let session = WeatherSession(coordinator: coordinator)
    session.select(.beijing)
    session.refresh(RefreshPlan.all)
    await session.waitUntilIdle()
    XCTAssertNil(session.snapshot)
    XCTAssertFalse(session.isRefreshing)
    XCTAssertEqual(session.failures, [.forecast])
  }

  func testProviderSelectionHasOneReadableSwitchPoint() {
    #if RAYN_WEATHERKIT
    XCTAssertEqual(RAYNProviderConfiguration.forecastSource, .weatherKit)
    #else
    XCTAssertEqual(RAYNProviderConfiguration.forecastSource, .openMeteo)
    #endif
    XCTAssertEqual(RAYNProviderConfiguration.airQualitySource, .openMeteo)
    XCTAssertEqual(RAYNProviderConfiguration.radarSource, .regional)
    XCTAssertEqual(RAYNProviderConfiguration.marineSource, .openMeteo)
    XCTAssertEqual(RAYNProviderConfiguration.locationSearchSource, .openMeteo)
  }

  func testInitialRefreshPlanDefersHeavySupplementarySources() {
    XCTAssertEqual(RefreshPlan.initial, Set([RefreshSource.forecast, .airQuality, .alerts]))
    XCTAssertEqual(RefreshPlan.all, Set(RefreshSource.allCases))
    XCTAssertFalse(RefreshPlan.initial.contains(.radar))
    XCTAssertFalse(RefreshPlan.initial.contains(.marine))
  }

  @MainActor
  func testSupplementaryRefreshMergesIntoExistingSnapshot() async {
    var fixture = WeatherSnapshot.testFixture
    let count = fixture.radar.frames.count
    fixture.radar = .unavailable
    let coordinator = RefreshCoordinator(providers: WeatherProviderSuite(
      forecast: FixtureForecastProvider(fixture: fixture), airQuality: FailingAirQualityProvider(),
      radar: FixtureRadarProvider(), marine: FailingMarineProvider()
    ))
    let session = WeatherSession(coordinator: coordinator)
    session.select(fixture.location)
    session.refresh([.forecast])
    await session.waitUntilIdle()
    XCTAssertEqual(session.snapshot?.radar, .unavailable)
    session.refresh([.radar])
    XCTAssertFalse(session.isRefreshing(.forecast))
    await session.waitUntilIdle()
    XCTAssertEqual(session.snapshot?.current.temperature, fixture.current.temperature)
    XCTAssertEqual(session.snapshot?.radar.frames.count, count)
    XCTAssertTrue(session.failures.isEmpty)
  }

  func testLocationProviderAcceptsInjectedTransport() async throws {
    let response = Data(
      #"{"results":[{"feature_code":"PPL","name":"测试城市","latitude":31.2,"longitude":121.5,"timezone":"Asia/Shanghai","country":"中国","admin1":"测试省"}]}"#
        .utf8)
    let provider = OpenMeteoLocationSearchProvider(
      httpClient: StaticHTTPClient(response: response), includeLocalPlaces: false
    )

    let results = try await provider.search(query: "测试")

    XCTAssertEqual(results.count, 1)
    XCTAssertEqual(results.first?.name, "测试城市")
    XCTAssertEqual(results.first?.latitude, 31.2)
  }

  func testRegionalCoverageUsesProviderCountryCodesWithoutGuessingFromCoordinates() async throws {
    let response = Data("""
      {"results":[
        {"feature_code":"PPL","name":"ニューヨーク","latitude":40.71427,"longitude":-74.00597,"timezone":"America/New_York","country":"アメリカ","country_code":"US"},
        {"feature_code":"PPL","name":"No label","latitude":40.71,"longitude":-74.01,"timezone":"America/New_York","country_code":" us "},
        {"feature_code":"PPL","name":"No country","latitude":40.71,"longitude":-74.01,"timezone":"America/New_York"},
        {"feature_code":"PPL","name":"Conflicting label","latitude":49.28,"longitude":-123.12,"timezone":"America/Vancouver","country":"United States","country_code":"CA"}
      ]}
      """.utf8)
    let provider = OpenMeteoLocationSearchProvider(httpClient: StaticHTTPClient(response: response), includeLocalPlaces: false)
    let results = try await provider.search(query: "New York City")
    XCTAssertEqual(results.map(\.countryCode), ["US", "US", nil, "CA"])
    XCTAssertEqual(results.map(USWeatherCoverage.includes), [true, true, false, false])
    XCTAssertEqual(results.map(USWeatherCoverage.includesCONUS), [true, true, false, false])
    XCTAssertEqual(results.first?.approximateDeviceLocation.countryCode, "US")
  }

  @MainActor
  func testLegacyJapaneseFavoriteGainsCountryCodeWithoutLosingSelectionOrForecast() async throws {
    let domain = "RAYNCountry." + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let store = SettingsStore(defaults: defaults)
    let legacy = Data("""
      [{"id":"11111111-1111-1111-1111-111111111111","name":"ニューヨーク","administrativeArea":"ニューヨーク州",
        "country":"アメリカ","latitude":40.71427,"longitude":-74.00597,"timezoneIdentifier":"America/New_York","isFavorite":true}]
      """.utf8)
    defaults.set(legacy, forKey: "RAYN.savedLocations")
    let original = try XCTUnwrap(store.loadPlaces().selected)
    XCTAssertNil(original.countryCode)
    XCTAssertTrue(USWeatherCoverage.includesCONUS(original))
    var fixture = WeatherSnapshot.testFixture
    fixture.location = original
    let coordinator = RefreshCoordinator(providers: WeatherProviderSuite(
      forecast: FixtureForecastProvider(fixture: fixture), airQuality: FailingAirQualityProvider(),
      radar: FailingRadarProvider(), marine: FailingMarineProvider()
    ))
    let state = AppState(refreshCoordinator: coordinator, settingsStore: store)
    state.start()
    defer { state.setActive(false) }
    var result = original
    result.id = UUID()
    result.countryCode = "US"
    state.chooseLocation(result)
    await state.weather.waitUntilIdle()
    state.chooseLocation(original)
    XCTAssertFalse(state.isRefreshing)
    XCTAssertEqual(state.snapshot?.location.countryCode, "US")
    XCTAssertEqual(state.snapshot?.location.matchesSelection(original), true)
    let restored = store.loadPlaces()
    XCTAssertEqual(restored.locations.count, 1)
    XCTAssertEqual(restored.selected?.countryCode, "US")
    XCTAssertEqual(restored.selected?.id, original.id)
  }

  func testRetryScheduleUsesTwoFiveFifteenMinuteBackoff() {
    let base = Date(timeIntervalSince1970: 10_000)
    var schedule = RetrySchedule()
    XCTAssertEqual(schedule.recordFailure(at: base).timeIntervalSince(base), 120)
    XCTAssertEqual(schedule.recordFailure(at: base).timeIntervalSince(base), 300)
    XCTAssertEqual(schedule.recordFailure(at: base).timeIntervalSince(base), 900)
    XCTAssertFalse(schedule.isReady(at: base.addingTimeInterval(899)))
    XCTAssertTrue(schedule.isReady(at: base.addingTimeInterval(900)))
    schedule.recordSuccess()
    XCTAssertEqual(schedule.failureCount, 0)
    XCTAssertNil(schedule.retryAt)
  }

  func testRadarNoCoverageModelIsSafe() {
    XCTAssertFalse(RadarSnapshot.unavailable.isAvailable)
    XCTAssertTrue(RadarSnapshot.unavailable.frames.isEmpty)
    XCTAssertEqual(
      RadarSnapshot.unavailable.message,
      String(localized: "No radar imagery is available for this area."))
  }

  func testHeavySceneHandoffAndRadarWarmupAreSerialized() {
    let mapActivationDelay =
      Double(RadarPerformancePolicy.mapActivationDelayNanoseconds) / 1_000_000_000
    XCTAssertGreaterThan(mapActivationDelay, ScenePerformancePolicy.fadeInDuration)
    XCTAssertLessThan(ScenePerformancePolicy.fadeOutDuration, ScenePerformancePolicy.fadeInDuration)
    XCTAssertGreaterThan(RadarPerformancePolicy.loadTimeoutNanoseconds, 12_000_000_000)
  }

  func testSceneOrderMatchesRemoteDirectionOrder() {
    XCTAssertEqual(
      BroadcastScene.allCases, [.current, .hourly, .daily, .radar, .airQuality, .astronomy])
  }

  func testSettingsDecodeFromOlderReleaseAddsSceneOrder() throws {
    let legacyJSON = Data(#"{"automaticRotation":false,"hiddenScenes":["radar"]}"#.utf8)
    let settings = try JSONDecoder().decode(AppSettings.self, from: legacyJSON)

    XCTAssertEqual(settings.orderedScenes, BroadcastScene.allCases)
    XCTAssertEqual(settings.hiddenScenes, [.radar])
    XCTAssertFalse(settings.automaticRotation)
  }

  func testSceneOrderRemovesDuplicatesAndAppendsNewScenes() {
    let proposed: [BroadcastScene] = [.daily, .current, .daily, .hourly]
    XCTAssertEqual(
      AppSettings.sanitizedSceneOrder(proposed),
      [.daily, .current, .hourly, .radar, .airQuality, .astronomy]
    )
  }

  func testNightDimmingAppliesOnlyWhenEnabledAtNight() {
    XCTAssertEqual(RAYNNightDimming.opacity(isDay: true, enabled: true), 0)
    XCTAssertEqual(RAYNNightDimming.opacity(isDay: false, enabled: false), 0)
    XCTAssertEqual(
      RAYNNightDimming.opacity(isDay: false, enabled: true),
      RAYNNightDimming.maxOpacity
    )
    XCTAssertGreaterThan(RAYNNightDimming.maxOpacity, 0)
    XCTAssertLessThanOrEqual(RAYNNightDimming.maxOpacity, 0.5)
  }

  func testClothingAdviceIsCompactAndWeatherAware() {
    var current = WeatherSnapshot.testFixture.current
    current.feelsLike = 27
    current.precipitationProbability = 75
    let advice = ClothingAdviceBuilder.make(from: current)
    XCTAssertEqual(advice.index, .light)
    XCTAssertEqual(advice.outfit, String(localized: "T-shirt or lightweight long sleeves"))
    XCTAssertTrue(advice.detail.contains(String(localized: "Rain is likely. Remember an umbrella.")))
  }

  @MainActor
  func testSceneNavigationSkipsHiddenScenes() async {
    let state = AppState(settingsStore: SettingsStore(defaults: nil))
    var settings = state.settings
    settings.hiddenScenes = [.hourly, .radar]
    state.applySettings(settings)
    state.select(scene: .current)
    state.navigator.step(by: 1)
    XCTAssertEqual(state.currentScene, .daily)
    state.applySettings(AppConfiguration.defaultSettings)
  }

  @MainActor
  func testAirQualityIsReachedFromHomeInsteadOfPrimaryRotationTabs() async {
    let state = AppState(settingsStore: SettingsStore(defaults: nil))

    XCTAssertFalse(state.visibleScenes.contains(.airQuality))
    state.select(scene: .airQuality)
    XCTAssertEqual(state.currentScene, .airQuality)

    state.select(scene: .current)
    XCTAssertEqual(state.currentScene, .current)
  }

  @MainActor
  func testRemoteNavigationAndPauseState() async {
    let state = AppState(settingsStore: SettingsStore(defaults: nil))
    var settings = state.settings
    settings.automaticRotation = false
    settings.hiddenScenes = [.radar]
    state.applySettings(settings)
    state.select(scene: .current)
    state.navigator.step(by: 1)
    XCTAssertEqual(state.currentScene, .hourly)
    state.navigator.step(by: -1)
    XCTAssertEqual(state.currentScene, .current)
    XCTAssertFalse(state.isPaused)
    state.togglePause()
    XCTAssertTrue(state.isPaused)
    state.togglePause()
    XCTAssertFalse(state.isPaused)
    state.applySettings(AppConfiguration.defaultSettings)
  }

  @MainActor
  func testFocusInteractionDoesNotPublishAWholeSceneUpdate() async {
    let state = AppState(settingsStore: SettingsStore(defaults: nil))
    withObservationTracking {
      _ = state.snapshot
      _ = state.currentScene
      _ = state.controlsVisible
    } onChange: {
      XCTFail("Extending an idle deadline must not invalidate the scene")
    }
    state.noteFocusInteraction()
    state.noteFocusInteraction()
  }

  func testBeijingUsesItsOwnTimezoneAndAllThemesExist() {
    XCTAssertEqual(SavedLocation.beijing.timezoneIdentifier, "Asia/Shanghai")
    XCTAssertGreaterThanOrEqual(WeatherTheme.allCases.count, 8)
  }

  func testSummaryCanRenderFahrenheit() {
    let summary = WeatherSummaryBuilder.make(from: .testFixture, unit: .fahrenheit)
    XCTAssertTrue(summary.headline.contains("℉"))
    XCTAssertFalse(summary.headline.contains("℃"))
  }

  #if os(tvOS)
  func testEverySupportedLocalizationBundleIsPackaged() throws {
    XCTAssertEqual(
      Set(L10n.supportedLanguageCodes),
      Set(["en", "fr", "de", "es", "it", "ja", "ko", "zh-Hans", "zh-Hant"])
    )
    for languageCode in L10n.supportedLanguageCodes {
      XCTAssertNotNil(
        L10n.bundle(for: languageCode),
        "Missing packaged localization for \(languageCode)"
      )
    }
  }

  func testRepresentativeTranslationsAreCompleteAndDistinct() throws {
    let expected = [
      "en": "Air Quality",
      "fr": "Qualité de l’air",
      "de": "Luftqualität",
      "es": "Calidad del aire",
      "it": "Qualità dell’aria",
      "ja": "大気質",
      "ko": "대기질",
      "zh-Hans": "空气质量",
      "zh-Hant": "空氣品質",
    ]

    for languageCode in L10n.supportedLanguageCodes {
      let bundle = try XCTUnwrap(L10n.bundle(for: languageCode))
      XCTAssertEqual(L10n.string("Air Quality", bundle: bundle), expected[languageCode])
      XCTAssertNotEqual(L10n.string("Settings", bundle: bundle), "")
      XCTAssertNotEqual(L10n.string("Precipitation Radar", bundle: bundle), "")
    }
  }

  func testChineseScriptBundlesRemainDistinct() throws {
    let simplified = try XCTUnwrap(L10n.bundle(for: "zh-CN"))
    let traditional = try XCTUnwrap(L10n.bundle(for: "zh-TW"))
    XCTAssertEqual(L10n.string("Settings", bundle: simplified), "设置")
    XCTAssertEqual(L10n.string("Settings", bundle: traditional), "設定")
  }

  #endif

  func testLocationSearchUsesSupportedSystemLanguageOrEnglishFallback() {
    let expected = [
      "en_US": "en", "fr_FR": "fr", "de_DE": "de", "es_ES": "es",
      "it_IT": "it", "ja_JP": "ja", "ko_KR": "ko", "zh_Hant_TW": "zh",
      "pt_BR": "en",
    ]
    for (identifier, languageCode) in expected {
      XCTAssertEqual(
        OpenMeteoLocationSearchProvider.requestLanguageCode(for: Locale(identifier: identifier)),
        languageCode
      )
    }
  }
}

extension WeatherSnapshot {
  static var testFixture: WeatherSnapshot {
    let location = SavedLocation.beijing
    let now = Date(timeIntervalSince1970: 1_755_000_000)
    let calendar = Calendar(identifier: .gregorian)
    let current = CurrentConditions(
      temperature: 28.4,
      feelsLike: 30.1,
      high: 31.2,
      low: 23.8,
      relativeHumidity: 68,
      dewPoint: 21.7,
      pressure: 1008.6,
      visibility: 18.0,
      cloudCover: 48,
      windSpeed: 16.0,
      windDirection: 135,
      windGust: 28.0,
      uvIndex: 6.4,
      precipitationProbability: 38,
      precipitation: 0.0,
      weatherCode: 2,
      isDay: true,
      sunrise: now.addingTimeInterval(-18_000),
      sunset: now.addingTimeInterval(28_800)
    )
    let hourly = (0..<24).map { offset in
      let date = calendar.date(byAdding: .hour, value: offset, to: now) ?? now
      return HourlyForecastPoint(
        time: date,
        temperature: 27 + sin(Double(offset) / 24 * Double.pi * 2) * 4,
        apparentTemperature: 29,
        precipitationProbability: offset == 3 ? 72 : 20,
        precipitation: offset == 3 ? 1.2 : 0,
        snowfall: 0,
        windSpeed: 12,
        windDirection: 135,
        weatherCode: offset == 3 ? 61 : 2,
        isDay: offset < 13
      )
    }
    let daily = [
      DailyForecastPoint(
        date: now,
        high: 31,
        low: 24,
        weatherCode: 2,
        precipitationProbability: 20,
        precipitation: 0,
        windSpeed: 12,
        windGust: 20,
        sunrise: current.sunrise,
        sunset: current.sunset
      )
    ]
    let air = AirQualitySnapshot(
      europeanAQI: 32,
      pm25: 18,
      pm10: 42,
      ozone: 96,
      nitrogenDioxide: 22,
      sulphurDioxide: 6,
      carbonMonoxide: 310,
      updatedAt: now,
      hourly: (0..<24).map { index in
        AirQualityPoint(time: now.addingTimeInterval(Double(index) * 3600), value: 28 + Double((index * 7) % 13))
      }
    )
    let frames = (0..<2).map { index in
      RadarFrame(
        timestamp: Int(now.timeIntervalSince1970) + index * 600, tilePath: nil, source: "test")
    }
    var snapshot = WeatherSnapshot(
      location: location,
      timezoneIdentifier: location.timezoneIdentifier,
      current: current,
      hourly: hourly,
      daily: daily,
      airQuality: air,
      radar: RadarSnapshot(frames: frames, selectedIndex: 1, isAvailable: true, message: nil),
      marine: MarineSnapshot(
        waveHeight: 0.8, waveDirection: 112, wavePeriod: 5.6, windWaveHeight: 0.5,
        swellWaveHeight: 0.4, updatedAt: now),
      alerts: [],
      summary: .empty,
      updatedAt: now,
      source: "test",
      isOffline: false,
      theme: .clearDay
    )
    snapshot.summary = WeatherSummaryBuilder.make(from: snapshot, at: snapshot.updatedAt)
    return snapshot
  }
}

private struct FixtureForecastProvider: ForecastProvider {
  let fixture: WeatherSnapshot
  func fetchForecast(for location: SavedLocation) async throws -> WeatherSnapshot { fixture }
}

private struct FailingForecastProvider: ForecastProvider {
  func fetchForecast(for location: SavedLocation) async throws -> WeatherSnapshot {
    throw WeatherProviderError.unavailable("offline")
  }
}

private struct FailingAirQualityProvider: AirQualityProvider {
  func fetchAirQuality(for location: SavedLocation) async throws -> AirQualitySnapshot {
    throw WeatherProviderError.unavailable("offline")
  }
}

private struct FailingRadarProvider: RadarProvider {
  func fetchRadar(for location: SavedLocation) async throws -> RadarSnapshot {
    throw WeatherProviderError.unavailable("offline")
  }
}

private struct FixtureRadarProvider: RadarProvider {
  func fetchRadar(for location: SavedLocation) async throws -> RadarSnapshot {
    WeatherSnapshot.testFixture.radar
  }
}

private struct FailingMarineProvider: MarineWeatherProvider {
  func fetchMarineWeather(for location: SavedLocation) async throws -> MarineSnapshot? {
    throw WeatherProviderError.unavailable("offline")
  }
}

private struct StaticHTTPClient: HTTPClient {
  let response: Data

  func data(for request: URLRequest) async throws -> Data {
    response
  }
}
