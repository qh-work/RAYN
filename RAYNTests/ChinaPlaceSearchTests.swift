import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if os(tvOS)
import UIKit
#endif
@testable import RAYN

final class ChinaPlaceSearchTests: XCTestCase {
    /// Any unexpected network attempt produces an empty result and a recorded URL.
    private actor Geocoder: HTTPClient {
        private(set) var urls: [URL] = []
        func data(for request: URLRequest) async throws -> Data {
            if let url = request.url { urls.append(url) }
            return Data(#"{"generationtime_ms":0.1}"#.utf8)
        }
    }

    func testCitiesExpandOneAdministrativeLevelOffline() async throws {
        let network = Geocoder()
        let provider = OpenMeteoLocationSearchProvider(httpClient: network)
        let results = try await provider.search(query: "福州")
        let city = try XCTUnwrap(results.first)
        XCTAssertEqual(city.name, "福州市")
        XCTAssertEqual(city.administrativeArea, "福建省")
        XCTAssertTrue((26...26.2).contains(city.latitude))
        XCTAssertTrue((119.2...119.4).contains(city.longitude))
        let names = Set(results.dropFirst().map(\.name))
        XCTAssertEqual(names, ["鼓楼区", "台江区", "仓山区", "马尾区", "晋安区", "长乐区", "闽侯县",
                               "连江县", "罗源县", "闽清县", "永泰县", "平潭县", "福清市"])
        XCTAssertTrue(results.dropFirst().allSatisfy { $0.administrativeArea == "福建省 · 福州市" })
        XCTAssertTrue(results.allSatisfy { $0.countryCode == "CN" && $0.timezoneIdentifier == "Asia/Shanghai" })
        XCTAssertTrue(results.allSatisfy { !$0.isFavorite && $0.hasValidCoordinates })
        XCTAssertEqual(Set(results.map(\.id)).count, results.count)
        let requests = await network.urls
        XCTAssertTrue(requests.isEmpty)
    }

    func testFullShortTraditionalAndPinyinQueriesResolveTheSameCity() async throws {
        let network = Geocoder()
        let provider = OpenMeteoLocationSearchProvider(httpClient: network)
        let baseline = try await provider.search(query: "青岛市")
        XCTAssertFalse(baseline.isEmpty)
        for query in ["山东青岛", "山东省 青岛市", "中國山東省青島市", "青岛城区", "青岛市区",
                      "qīng dǎo", "QINGDAO", "Ｑｉｎｇ－Ｄａｏ", "qingdaoshi",
                      "Shandong Qingdao", "370200", "cn-370200"] {
            let result = try await provider.search(query: query)
            XCTAssertEqual(result, baseline, query)
        }
        let requests = await network.urls
        XCTAssertTrue(requests.isEmpty)
    }

    func testDistrictNamesCanRepeatWithinAndAcrossProvinces() throws {
        let index = ChinaPlaceSearch.bundled
        let results = index.search("鼓楼区")
        let nanjing = try XCTUnwrap(results.first { $0.administrativeArea == "江苏省 · 南京市" })
        let xuzhou = try XCTUnwrap(results.first { $0.administrativeArea == "江苏省 · 徐州市" })
        let fuzhou = try XCTUnwrap(results.first { $0.administrativeArea == "福建省 · 福州市" })
        XCTAssertFalse(nanjing.hasSameCoordinates(as: fuzhou))
        XCTAssertFalse(nanjing.hasSameCoordinates(as: xuzhou))
        XCTAssertEqual(Set(index.search("江苏鼓楼区").map(\.id)), [nanjing.id, xuzhou.id])
        for query in ["福州鼓楼", "福州市鼓樓區", "福建省 鼓楼区", "福建福州市鼓楼区",
                      "福建省福州鼓楼", "fuzhou gulou", "fuzhoushi gulouqu"] {
            XCTAssertEqual(index.search(query).first, fuzhou, query)
        }
        XCTAssertEqual(index.search("南京鼓楼区").first, nanjing)
        XCTAssertTrue(index.search("gulou").contains(fuzhou))
        XCTAssertTrue(index.search("鼓楼").contains(nanjing))
        XCTAssertTrue(index.search("河南福州鼓楼区").isEmpty)
    }

    func testBundledTownsResolveByParentFullAddressAndPinyinOffline() async throws {
        #if os(tvOS)
        let data = try XCTUnwrap(NSDataAsset(name: "ChinaPlaces")).data
        #else
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["RAYN_TEST_CHINA_PLACES"])
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        #endif
        let text = try XCTUnwrap(String(data: data, encoding: .utf8))
        let rows = text.split(whereSeparator: \.isNewline).map {
            $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        }
        let valid = rows.filter { $0.count == 7 }
        XCTAssertEqual(valid.count, rows.count)
        let districts = Dictionary(uniqueKeysWithValues: valid.filter { $0[0].count == 6 }.map { ($0[0], $0) })
        let towns = valid.filter { $0[0].count == 9 }
        XCTAssertFalse(towns.isEmpty)
        let network = Geocoder()
        let provider = OpenMeteoLocationSearchProvider(httpClient: network)
        for row in towns {
            let district = try XCTUnwrap(districts[String(row[0].prefix(6))])
            let town = try XCTUnwrap(ChinaPlaceSearch.bundled.search(row[0]).first)
            let parents = [row[1], row[2], district[3]]
            XCTAssertEqual(town.name, row[3])
            XCTAssertEqual(town.administrativeArea, parents.joined(separator: " · "))
            let districtResults = try await provider.search(query: parents.joined())
            XCTAssertEqual(districtResults.first?.name, district[3])
            XCTAssertEqual(districtResults.filter { $0 == town }.count, 1)
            XCTAssertFalse(ChinaPlaceSearch.bundled.search(row[2]).contains(town))
            for query in [district[3] + row[3], row[2] + row[3], parents.joined() + row[3], district[6] + row[6]] {
                let hits = try await provider.search(query: query)
                XCTAssertTrue(hits.contains(town))
            }
        }
        let requests = await network.urls
        XCTAssertTrue(requests.isEmpty)
    }

    func testAStreetRequiresItsOwnDistrictEvenWhenItAppearsFirstInTheFile() {
        let index = ChinaPlaceSearch(data: Data("""
        440106001\t广东省\t广州市\t五山街道\t23.15\t113.34\twushan
        440104002\t广东省\t广州市\t洪桥街道\t23.14\t113.26\thongqiao
        440106\t广东省\t广州市\t天河区\t23.12\t113.36\ttianhe
        440100\t广东省\t广州市\t\t23.13\t113.26\tguangzhou
        """.utf8))
        for query in ["天河五山", "廣東省廣州市天河區五山街道", "guangzhou tianhe wushan", "Wǔ Shān Jiē Dào"] {
            XCTAssertEqual(index.search(query).map(\.name), ["五山街道"], query)
        }
        XCTAssertEqual(index.search("天河区").map(\.name), ["天河区", "五山街道"])
        XCTAssertTrue(index.search("洪桥街道").isEmpty)
        XCTAssertTrue(index.search("越秀区五山").isEmpty)
    }

    func testAlternateAddressesUseCurrentNamesAndCoordinates() {
        let index = ChinaPlaceSearch.bundled
        for (query, current) in [("liuan", "六安市"), ("urumqi", "乌鲁木齐市"),
                                 ("Tibet Lhasa", "拉萨市"), ("Inner Mongolia Hohhot", "呼和浩特市")] {
            let result = index.search(query).first
            XCTAssertEqual(result?.name, current, query)
            XCTAssertTrue(index.search(current).contains { $0 == result }, query)
        }
    }

    func testPrefixSearchRespectsParentScopeAndNeverExpandsUnconfirmedDistricts() {
        let index = ChinaPlaceSearch.bundled
        XCTAssertEqual(index.search("福建厦门集").map(\.name), ["集美区"])
        XCTAssertTrue(index.search("青岛集美").isEmpty)
        let partial = index.search("qingd")
        XCTAssertTrue(partial.contains { $0.name == "青岛市" })
        XCTAssertFalse(partial.contains { $0.name == "市南区" })
        XCTAssertTrue(index.search("福建省").contains { $0.name == "厦门市" })
        XCTAssertTrue(index.search("福建省").allSatisfy { $0.administrativeArea == "福建省" })
    }

    func testPinyinAndScriptFoldingKeepDistinctOfficialNames() {
        let index = ChinaPlaceSearch.bundled
        XCTAssertEqual(index.search("Lǚliáng").first?.name, "吕梁市")
        XCTAssertEqual(index.search("lu:liang").first?.name, "吕梁市")
        XCTAssertEqual(index.search("lvliang").first?.name, "吕梁市")
        XCTAssertEqual(index.search("Lùliáng").first?.name, "陆良县")
        XCTAssertEqual(index.search("乾縣").first?.name, "乾县")
        XCTAssertEqual(index.search("阿坝州九寨沟县").first?.name, "九寨沟县")
        XCTAssertEqual(index.search("云南丽江玉龙").first?.name, "玉龙纳西族自治县")
        XCTAssertEqual(index.search("怒江贡山").first?.name, "贡山独龙族怒族自治县")
        XCTAssertEqual(index.search("鄂温克旗").first?.name, "鄂温克族自治旗")
        XCTAssertEqual(index.search("ewenke").first?.name, "鄂温克族自治旗")
        XCTAssertEqual(index.search("甘肃东乡县").first?.name, "东乡族自治县")
        XCTAssertEqual(index.search("新疆察布查尔县").first?.name, "察布查尔锡伯自治县")
        XCTAssertEqual(index.search("chabuchaer").first?.name, "察布查尔锡伯自治县")
        XCTAssertEqual(Set(index.search("dongxiang").map(\.name)), ["东乡区", "东乡族自治县"])
        XCTAssertEqual(index.search("东乡"), index.search("dongxiang"))
        XCTAssertEqual(index.search("上海浦东").first?.name, "浦东新区")
        XCTAssertEqual(index.search("Xi’an").first?.name, "西安市")
    }

    func testCityResultsAreNotLimitedByTheRemoteGeocoderPageSize() throws {
        let results = ChinaPlaceSearch.bundled.search("北京")
        XCTAssertEqual(results.first?.name, "北京市")
        XCTAssertGreaterThan(results.count, 8)
        let chaoyang = try XCTUnwrap(results.first { $0.name == "朝阳区" })
        XCTAssertEqual(chaoyang.administrativeArea, "北京市")
        XCTAssertEqual(ChinaPlaceSearch.bundled.search("北京市朝阳区"), [chaoyang])
    }

    func testDistrictNamesKeepInternalAdministrativeCharacters() {
        let index = ChinaPlaceSearch(data: Data("""
        370103\t山东省\t济南市\t市中区\t36.65\t117.00\tshizhong
        370100\t山东省\t济南市\t\t36.65\t117.12\tjinan
        140302\t山西省\t阳泉市\t城区\t37.85\t113.61\tchengqu
        140502\t山西省\t晋城市\t城区\t35.50\t112.85\tchengqu
        341021\t安徽省\t黄山市\t歙县\t29.87\t118.44\tshexian
        450103\t广西壮族自治区\t南宁市\t青秀区\t22.79\t108.49\tqingxiu
        """.utf8))
        for query in ["济南市中区", "济南市市中区", "山東濟南市中", "jinan shizhong"] {
            XCTAssertEqual(index.search(query).map(\.name), ["市中区"], query)
        }
        XCTAssertEqual(index.search("城区").count, 2)
        XCTAssertEqual(index.search("晋城城区").first?.administrativeArea, "山西省 · 晋城市")
        XCTAssertEqual(index.search("广西南宁青秀").first?.name, "青秀区")
        XCTAssertEqual(index.search("shexian").first?.name, "歙县")
        XCTAssertTrue(index.search("区").isEmpty)
    }

    func testDamagedRecordsAreSkippedWithoutDuplicateChoices() {
        let valid = "330100\t浙江省\t杭州市\t\t30.27\t120.16\thangzhou"
        let lines = ["# Source notice", "330102\tmissing", valid, valid, "abcdef\t浙江省\t杭州市\t无效区\t1\t2\tx",
                     "330103\t浙江省\t杭州市\t无效区\tNaN\t120\tx", "330104\t浙江省\t杭州市\t无效区\t30\t200\tx"]
        let index = ChinaPlaceSearch(data: Data(lines.joined(separator: "\r\n").utf8))
        XCTAssertEqual(index.search("杭州").map(\.name), ["杭州市"])
        XCTAssertTrue(ChinaPlaceSearch(data: Data([0xff])).search("杭州").isEmpty)
    }

    func testRemoteOnlyInternationalQueriesRespectCountryFilters() async throws {
        let network = Geocoder()
        let provider = OpenMeteoLocationSearchProvider(httpClient: network, includeLocalPlaces: false)
        for query in ["巴黎", "London", "紐約", "Vancouver", "Tokyo", "Linz"] {
            _ = try await provider.search(query: query)
        }
        let urls = await network.urls
        let requests = urls.map { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems ?? [] }
        XCTAssertEqual(requests.map { $0.first { $0.name == "name" }?.value },
                       ["巴黎", "London", "New York City", "Vancouver", "Tokyo", "Linz"])
        XCTAssertEqual(requests.map { $0.first { $0.name == "countryCode" }?.value }, [nil, "GB", "US", nil, nil, nil])
    }

    func testRemoteOnlyChecksDoNotConsultOrCreditTheLocalDirectory() async throws {
        let network = Geocoder()
        let local = OpenMeteoLocationSearchProvider(httpClient: network)
        let remote = OpenMeteoLocationSearchProvider(httpClient: network, includeLocalPlaces: false)
        XCTAssertTrue(local.dataAttributions.contains(.wikidata))
        XCTAssertFalse(remote.dataAttributions.contains(.wikidata))
        let results = try await remote.search(query: "厦门")
        XCTAssertTrue(results.isEmpty)
        let requests = await network.urls
        XCTAssertEqual(requests.count, 1)
    }

    func testCancelledQueriesDoNotLeakToTheGlobalGeocoder() async {
        let network = Geocoder()
        let provider = OpenMeteoLocationSearchProvider(httpClient: network)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await provider.search(query: "London")
        }
        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {
            let requests = await network.urls
            XCTAssertTrue(requests.isEmpty)
        } catch { XCTFail("Unexpected error: \(error)") }
    }
}

final class OnlinePlaceSearchTests: XCTestCase {
    private actor Directory: HTTPClient {
        private(set) var requests: [URLRequest] = []
        let responses: [String: String]
        let cancelAfter: String?

        init(_ responses: [String: String], cancelAfter: String? = nil) {
            self.responses = responses
            self.cancelAfter = cancelAfter
        }

        func data(for request: URLRequest) async throws -> Data {
            requests.append(request)
            guard let url = request.url, url.scheme == "https", request.timeoutInterval <= 12 else {
                throw URLError(.badURL)
            }
            let params = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            func value(_ key: String) -> String { params.first { $0.name == key }?.value ?? "" }
            let key: String
            switch (url.host, url.path) {
            case ("geocoding-api.open-meteo.com", "/v1/search"): key = "places"
            case ("geocoding-api.open-meteo.com", "/v1/get"): key = value("id")
            case ("www.wikidata.org", "/w/api.php"):
                key = value("action") == "wbgetclaims" ? value("entity") : value("action")
            case ("api.ror.org", "/v2/organizations"): key = "schools"
            default: throw URLError(.badURL)
            }
            if key == cancelAfter { withUnsafeCurrentTask { $0?.cancel() } }
            guard let data = responses[key] else { throw URLError(.timedOut) }
            return Data(data.utf8)
        }

        func values(_ key: String) -> [String] {
            requests.compactMap { request in
                guard let url = request.url else { return nil }
                return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
                    .first { $0.name == key }?.value
            }
        }
    }

    private func city(_ id: Int, code: String = "PPLA", country: String = "US",
                      timezone: String = "America/New_York", population: Int = 75_000) -> String {
        """
        {"id":\(id),"name":"Town \(id)","timezone":"\(timezone)","latitude":39.\(id),"longitude":-82,
        "feature_code":"\(code)","country_code":"\(country)","country":"\(country)","admin1":"Region \(id)",
        "population":\(population)}
        """
    }

    private func school(_ qid: String, cities: [Int], status: String = "active",
                        kind: String = "education", source: String = "wikidata") -> String {
        let locations = cities.map { #"{"geonames_id":\#($0),"geonames_details":{"country_code":"US","name":"Source City"}}"# }
        return """
        {"status":"\(status)","types":["\(kind)"],"external_ids":[{"type":"\(source)","all":["\(qid)"]}],
        "names":[{"value":"Campus \(qid)","types":["ror_display"]}],"locations":[\(locations.joined(separator: ","))]}
        """
    }

    private let empty = #"{"generationtime_ms":0.12}"#
    private let hits = #"{"query":{"search":[{"title":"Q1"},{"title":"Q2"},{"title":"Q1"},{"title":"Q3 OR Q4"},{"title":"Q５"}]}}"#

    func testSameNamePlacesKeepRegionalDetailsAndDoNotTriggerAnotherService() async throws {
        let rows = [city(1), city(2, country: "CA"), city(3, code: "ADM2"), city(4, code: "ADM5")]
            .map { $0.replacingOccurrences(of: "Town [0-9]", with: "Bridgeport", options: .regularExpression) }
        let network = Directory(["places": #"{"results":[\#(rows.joined(separator: ","))]}"#])
        let results = try await OpenMeteoLocationSearchProvider(httpClient: network).suggestions(query: "Bridgeport")
        XCTAssertEqual(results.map(\.location.subtitle), ["Region 1 · US", "Region 2 · CA", "Region 3 · US", "Region 4 · US"])
        XCTAssertTrue(results.allSatisfy { $0.schools.isEmpty })
        let count = await network.requests.count
        XCTAssertEqual(count, 1)
    }

    func testBroadRegionsHospitalsAndAirportsNeverBecomeForecastLocations() async throws {
        let rows = ["ADM1", "PCLI", "AIRP", "AIRH", "HSP"].map { city(10, code: $0) }
        let network = Directory(["places": #"{"results":[\#(rows.joined(separator: ","))]}"#,
                                 "query": #"{"query":{"search":[]}}"#])
        let results = try await OpenMeteoLocationSearchProvider(httpClient: network).search(query: "Highland Province")
        XCTAssertTrue(results.isEmpty)
        let terms = await network.values("srsearch")
        XCTAssertEqual(terms, ["Highland haswbstatement:P6782"])
    }

    func testSchoolsAreVerifiedOrderedAndKeptSeparateFromSavedLocations() async throws {
        let registry = [school("Q2", cities: [22]), school("Q1", cities: [11, 11]), school("Q3", cities: [33]),
                        school("Q1", cities: [44], status: "inactive"), school("Q1", cities: [55], kind: "healthcare"),
                        school("Q2", cities: [66], source: "grid")]
        let network = Directory([
            "places": empty, "query": hits, "schools": #"{"items":[\#(registry.joined(separator: ","))]}"#,
            "wbgetentities": #"{"entities":{"Q1":{"labels":{"zh":{"value":"山谷大学"},"zh-cn":{"value":"青谷大学"}}},"Q2":{"labels":{"zh":{"value":"青谷学院"}}}}}"#,
            "11": city(11), "22": city(22)
        ])
        let provider: LocationSearchProvider = OpenMeteoLocationSearchProvider(httpClient: network)
        XCTAssertTrue(provider.dataAttributions.contains(.ror))
        let results = try await provider.suggestions(query: "青谷州")
        XCTAssertEqual(results.map(\.location.name), ["Town 11", "Town 22"])
        XCTAssertEqual(results.map(\.schools), [["青谷大学"], ["青谷学院"]])
        XCTAssertEqual(results.first?.title, "Town 11  ·  Source City")
        let saved = String(decoding: try JSONEncoder().encode(results.map(\.location)), as: UTF8.self)
        XCTAssertFalse(saved.contains("青谷"))
        XCTAssertFalse(saved.contains("Campus Q2"))
        let ids = await network.values("id")
        let ror = await network.values("query.advanced")
        let type = await network.values("filter")
        let terms = await network.values("srsearch")
        XCTAssertEqual(terms, ["青谷 haswbstatement:P6782"])
        XCTAssertEqual(ror, ["external_ids.all:(Q1 OR Q2)"])
        XCTAssertEqual(type, ["types:education"])
        XCTAssertEqual(ids.sorted(), ["11", "22"])
    }

    func testOnlyTopThreeDistinctCitiesAreCheckedAndFailedSiblingsDoNotHideGoodResults() async throws {
        let network = Directory([
            "places": #"{"results":[\#(city(1))]}"#, "query": hits,
            "schools": #"{"items":[\#(school("Q1", cities: [1, 1])),\#(school("Q2", cities: [1, 2, 3, 4]))]}"#,
            "1": city(1), "2": city(9), "3": city(3, country: "CA")
        ])
        let results = try await OpenMeteoLocationSearchProvider(httpClient: network).suggestions(query: "West University")
        XCTAssertEqual(results.map(\.location.name), ["Town 1"])
        XCTAssertEqual(results.first?.schools, ["Campus Q1", "Campus Q2"])
        let ids = await network.values("id")
        XCTAssertEqual(ids.sorted(), ["1", "2", "3"])
    }

    func testSmallTownSurvivesDirectoryOutageButFailuresWithoutAPlaceAreReported() async throws {
        let network = Directory(["places": #"{"results":[\#(city(7, population: 3000))]}"#])
        let result = try await OpenMeteoLocationSearchProvider(httpClient: network).search(query: "Highland")
        XCTAssertEqual(result.map(\.name), ["Town 7"])
        let terms = await network.values("srsearch")
        XCTAssertEqual(terms.count, 1)

        for payload in [city(1, timezone: "No/SuchZone"), city(1, code: "ADM1"), city(2), city(1, country: "CA")] {
            let broken = Directory(["places": empty, "query": hits,
                                    "schools": #"{"items":[\#(school("Q1", cities: [1]))]}"#, "1": payload])
            do {
                _ = try await OpenMeteoLocationSearchProvider(httpClient: broken).suggestions(query: "Highland")
                XCTFail("Unverified city should not be treated as a normal empty result")
            } catch WeatherProviderError.invalidResponse {}
        }
    }

    func testSpecificCitiesAndCountiesUseLocationClaimsInsteadOfSchools() async throws {
        let responses = [
            "places": empty, "query": hits,
            "Q1": #"{"claims":{"P1566":[{"rank":"deprecated","mainsnak":{"datavalue":{"value":"99"}}},{"rank":"normal","mainsnak":{"datavalue":{"value":"1"}}}]}}"#,
            "Q2": #"{"claims":{"P1566":[{"rank":"normal","mainsnak":{"datavalue":{"value":"2"}}}]}}"#,
            "1": city(1), "2": city(2, code: "ADM2")
        ]
        for (term, count) in [("Highland City", 1), ("Highland County", 2)] {
            let network = Directory(responses)
            let results = try await OpenMeteoLocationSearchProvider(httpClient: network).suggestions(query: term)
            XCTAssertEqual(results.count, count)
            XCTAssertTrue(results.allSatisfy { $0.schools.isEmpty })
            let terms = await network.values("srsearch")
            XCTAssertEqual(terms, [term + " haswbstatement:P1566"])
            let ids = await network.values("id")
            XCTAssertEqual(ids.count, count)
        }
    }

    func testCancelledSchoolQueriesDoNotProceedToAnotherService() async throws {
        let network = Directory(["places": empty, "query": hits], cancelAfter: "query")
        let task = Task { try await OpenMeteoLocationSearchProvider(httpClient: network).search(query: "Hill College") }
        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {}
        let count = await network.requests.count
        XCTAssertEqual(count, 1)
    }
}
