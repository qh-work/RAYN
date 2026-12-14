import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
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

    func testBundledLianyungangIncludesItsDistrictsAndCountiesOffline() async throws {
        let network = Geocoder()
        let provider = OpenMeteoLocationSearchProvider(httpClient: network)
        let results = try await provider.search(query: "连云港")
        let city = try XCTUnwrap(results.first)
        XCTAssertEqual(city.name, "连云港市")
        XCTAssertEqual(city.administrativeArea, "江苏省")
        XCTAssertTrue((34.4...34.9).contains(city.latitude))
        XCTAssertTrue((119...119.5).contains(city.longitude))
        let names = Set(results.dropFirst().map(\.name))
        XCTAssertTrue(names.isSuperset(of: ["连云区", "海州区", "赣榆区", "东海县", "灌云县", "灌南县"]))
        XCTAssertFalse(names.contains("新浦街道"), "Expand one administrative level at a time")
        XCTAssertTrue(results.allSatisfy { $0.countryCode == "CN" && $0.timezoneIdentifier == "Asia/Shanghai" })
        XCTAssertTrue(results.allSatisfy { !$0.isFavorite && $0.hasValidCoordinates })
        XCTAssertEqual(Set(results.map(\.id)).count, results.count)
        let requests = await network.urls
        XCTAssertTrue(requests.isEmpty)
    }

    func testFullShortTraditionalAndPinyinQueriesResolveTheSameCity() async throws {
        let network = Geocoder()
        let provider = OpenMeteoLocationSearchProvider(httpClient: network)
        let baseline = try await provider.search(query: "连云港市")
        XCTAssertFalse(baseline.isEmpty)
        for query in ["江苏连云港", "江苏省 连云港市", "中國江蘇省連雲港市", "连云港城区", "连云港市区",
                      "lián yún gǎng", "LIANYUNGANG", "Ｌｉａｎ－Ｙｕｎ－Ｇａｎｇ", "lianyungangshi",
                      "Jiangsu Lianyungang", "320700", "cn-320700", "LYG"] {
            let result = try await provider.search(query: query)
            XCTAssertEqual(result, baseline, query)
        }
        let requests = await network.urls
        XCTAssertTrue(requests.isEmpty)
    }

    func testHaizhouCanBeChosenByParentWithoutConfusingLiaoningAndJiangsu() throws {
        let index = ChinaPlaceSearch.bundled
        let results = index.search("海州区")
        let jiangsu = try XCTUnwrap(results.first { $0.administrativeArea == "江苏省 · 连云港市" })
        let liaoning = try XCTUnwrap(results.first { $0.administrativeArea == "辽宁省 · 阜新市" })
        XCTAssertFalse(jiangsu.hasSameCoordinates(as: liaoning))
        for query in ["连云港海州", "連雲港市海州區", "江苏省 海州区", "江苏连云港市海州区",
                      "江苏省连云港海州", "lianyungang haizhou", "lianyungangshi haizhouqu"] {
            let matches = index.search(query)
            XCTAssertEqual(matches.first, jiangsu, query)
            XCTAssertTrue(matches.dropFirst().allSatisfy { $0.administrativeArea == "江苏省 · 连云港市 · 海州区" })
            XCTAssertEqual(matches.filter { $0.name == "海州街道" }.count, 1)
            XCTAssertTrue(matches.contains { $0.name == "新浦街道" })
        }
        XCTAssertEqual(index.search("阜新海州区"), [liaoning])
        XCTAssertTrue(index.search("haizhou").contains(jiangsu))
        XCTAssertTrue(index.search("海州").contains(liaoning))
        XCTAssertTrue(index.search("辽宁连云港海州区").isEmpty)
    }

    func testTownCanBeQualifiedByItsDistrictOrItsEntireAddress() async throws {
        let network = Geocoder()
        let provider = OpenMeteoLocationSearchProvider(httpClient: network)
        for query in ["墟沟街道", "连云区墟沟", "连云港墟沟", "江蘇省連雲港市連雲區墟溝街道",
                      "lianyungang lianyun xugou", "Xūgōu Jiēdào"] {
            let hits = try await provider.search(query: query)
            XCTAssertEqual(hits.map(\.name), ["墟沟街道"], query)
            XCTAssertEqual(hits.first?.administrativeArea, "江苏省 · 连云港市 · 连云区")
        }
        let town = try await provider.search(query: "赣榆青口")
        XCTAssertEqual(town.first?.name, "青口镇")
        let requests = await network.urls
        XCTAssertTrue(requests.isEmpty)
    }

    func testAStreetRequiresItsOwnDistrictEvenWhenItAppearsFirstInTheFile() {
        let index = ChinaPlaceSearch(data: Data("""
        320706012\t江苏省\t连云港市\t花果山街道\t34.64\t119.24\thuaguoshan
        320703001\t江苏省\t连云港市\t墟沟街道\t34.74\t119.36\txugou
        320706\t江苏省\t连云港市\t海州区\t34.57\t119.13\thaizhou
        320700\t江苏省\t连云港市\t\t34.59\t119.18\tlianyungang
        """.utf8))
        XCTAssertEqual(index.search("海州花果山").first?.name, "花果山街道")
        XCTAssertEqual(index.search("海州区").map(\.name), ["海州区", "花果山街道"])
        XCTAssertTrue(index.search("墟沟街道").isEmpty)
        XCTAssertTrue(index.search("连云区花果山").isEmpty)
    }

    func testAlternateAddressesUseCurrentNamesAndCoordinates() {
        let index = ChinaPlaceSearch.bundled
        for (query, current) in [("连云港新浦区", "海州区"), ("赣榆县", "赣榆区"),
                                 ("徐圩新区", "徐圩街道"), ("东海城区", "牛山街道"),
                                 ("320722001", "牛山街道"), ("Tibet Lhasa", "拉萨市"),
                                 ("Inner Mongolia Hohhot", "呼和浩特市")] {
            let result = index.search(query).first
            XCTAssertEqual(result?.name, current, query)
            XCTAssertTrue(index.search(current).contains { $0 == result }, query)
        }
    }

    func testPrefixSearchRespectsParentScopeAndNeverExpandsUnconfirmedDistricts() {
        let index = ChinaPlaceSearch.bundled
        XCTAssertEqual(index.search("江苏连云港花果").map(\.name), ["花果山街道"])
        XCTAssertTrue(index.search("阜新花果").isEmpty)
        let partial = index.search("lianyu")
        XCTAssertTrue(partial.contains { $0.name == "连云港市" })
        XCTAssertFalse(partial.contains { $0.name == "海州区" })
        XCTAssertTrue(index.search("江苏省").contains { $0.name == "连云港市" })
        XCTAssertTrue(index.search("江苏省").allSatisfy { $0.administrativeArea == "江苏省" })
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
        let valid = "320700\t江苏省\t连云港市\t\t34.6\t119.2\tlianyungang"
        let lines = ["# Source notice", "320702\tmissing", valid, valid, "abcdef\t江苏省\t连云港市\t无效区\t1\t2\tx",
                     "320703\t江苏省\t连云港市\t无效区\tNaN\t119\tx", "320704\t江苏省\t连云港市\t无效区\t34\t200\tx"]
        let index = ChinaPlaceSearch(data: Data(lines.joined(separator: "\r\n").utf8))
        XCTAssertEqual(index.search("连云港").map(\.name), ["连云港市"])
        XCTAssertTrue(ChinaPlaceSearch(data: Data([0xff])).search("连云港").isEmpty)
    }

    func testUnmatchedInternationalSearchesKeepTheExistingRemoteQueries() async throws {
        let network = Geocoder()
        let provider = OpenMeteoLocationSearchProvider(httpClient: network)
        for query in ["巴黎", "London", "紐約", "Vancouver", "Tokyo", "Linz"] {
            _ = try await provider.search(query: query)
        }
        let urls = await network.urls
        let requests = urls.map { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems ?? [] }
        XCTAssertEqual(requests.map { $0.first { $0.name == "name" }?.value },
                       ["巴黎", "London", "New York City", "Vancouver", "Tokyo", "Linz"])
        XCTAssertEqual(requests.map { $0.first { $0.name == "countryCode" }?.value }, [nil, "GB", "US", "CA", nil, nil])
    }

    func testRemoteOnlyChecksDoNotConsultOrCreditTheLocalDirectory() async throws {
        let network = Geocoder()
        let local = OpenMeteoLocationSearchProvider(httpClient: network)
        let remote = OpenMeteoLocationSearchProvider(httpClient: network, includeLocalPlaces: false)
        XCTAssertTrue(local.dataAttributions.contains(.wikidata))
        XCTAssertFalse(remote.dataAttributions.contains(.wikidata))
        let results = try await remote.search(query: "连云港")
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
