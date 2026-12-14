import XCTest
import Synchronization
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import RAYN

/// Synthetic public-area CAP messages. No test contacts a weather service.
final class ChinaBulletinTests: XCTestCase {
    private typealias Provider = ChinaBulletinProvider
    private let now = Date(timeIntervalSince1970: 1_786_852_800)
    private let office = "Test,Office"
    private let baseID = "11010141600000_20260816113000"
    private let updateID = "11010141600000_20260816114000"
    private let cancelID = "11010141600000_20260816115000"
    private let url = "https://alert-hub-hko.s3.amazonaws.com/cn-cma-xx/2026/08/16/03/30/2026-08-16-03-30-01-100-ff001.xml"

    private func date(_ offset: TimeInterval) -> String {
        ISO8601DateFormatter().string(from: now.addingTimeInterval(offset))
    }

    private func bulletin(id: String? = nil, type: String = "Alert", offset: TimeInterval = -1_800,
                          replaces: String? = nil, expiry: TimeInterval? = nil, code: String = "110101000000") -> String {
        let reference = replaces.map { "<references>\(office),\($0),\(date(offset))</references>" } ?? ""
        let expires = expiry.map { "<expires>\(date($0))</expires>" } ?? ""
        return """
        <alert xmlns="urn:oasis:names:tc:emergency:cap:1.2">
          <identifier>\(id ?? baseID)</identifier><sender>\(office)</sender>
          <sent>\(date(offset))</sent><status>Actual</status><msgType>\(type)</msgType><scope>Public</scope>
          \(reference)
          <info><language>en-US</language><headline>Test English</headline></info>
          <info>
            <language>zh-CN</language><effective>\(date(offset))</effective>\(expires)
            <senderName>测试气象台</senderName><headline>样本通报</headline>
            <description><![CDATA[测试正文]]></description><instruction>测试指引</instruction>
            <area><areaDesc>东城区</areaDesc><geocode>
              <valueName>CPEAS Geographic Code</valueName><value>\(code)</value>
            </geocode></area>
          </info>
        </alert>
        """
    }

    private func parse(_ xml: String, id: String? = nil) throws -> Provider.Message {
        try Provider.parseMessage(Data(xml.utf8), identifier: id ?? baseID, at: now)
    }

    private func rss(_ entries: [(String, String)]) -> Data {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .gmt
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        let items = entries.map {
            "<item><guid>\($0.0)</guid><link>\($0.1)</link><dc:date>\(date(-1_200))</dc:date></item>"
        }.joined()
        let result = """
        <rss xmlns:dc="http://purl.org/dc/elements/1.1/"><channel>
        <pubDate>\(formatter.string(from: now))</pubDate>\(items)
        </channel></rss>
        """
        return Data(result.utf8)
    }

    func testGeocodesRespectMunicipalityCityDistrictAndTownBoundaries() throws {
        let city = try XCTUnwrap(ChinaBulletinArea(code: "110000"))
        let district = try XCTUnwrap(ChinaBulletinArea(code: "110101"))
        let town = try XCTUnwrap(ChinaBulletinArea(code: "110101001"))
        XCTAssertTrue(city.matches("110102000000"))
        XCTAssertFalse(city.matches("120101000000"))
        XCTAssertFalse(district.matches("110102000000"))
        XCTAssertTrue(district.matches("110100000000"))
        XCTAssertTrue(district.matches("110000000000"))
        XCTAssertEqual(district.priority(for: "110101"), 0)
        XCTAssertEqual(district.priority(for: "110100"), 1)
        XCTAssertEqual(district.priority(for: "110000"), 2)
        XCTAssertNil(district.priority(for: "110102"))
        XCTAssertTrue(district.matches("110101003000"))
        XCTAssertTrue(town.matches("110101000000"))
        XCTAssertTrue(town.matches("110101001023"))
        XCTAssertFalse(town.matches("110101003000"))
        XCTAssertFalse(district.matches("110101abc000"))
        XCTAssertFalse(district.matches("110101"))
        let prefecture = try XCTUnwrap(ChinaBulletinArea(code: "330100"))
        XCTAssertTrue(prefecture.matches("330102000000"))
        XCTAssertFalse(prefecture.matches("330200000000"))
        XCTAssertNil(ChinaBulletinArea(code: "330000"))
        XCTAssertNil(ChinaBulletinArea(code: "1101"))
        XCTAssertNil(ChinaBulletinArea(code: "810000"))
    }

    func testDirectoryPersistsCodeAndRecoversExactLegacyRowsWithoutGuessing() throws {
        let search = ChinaPlaceSearch.bundled
        let choice = try XCTUnwrap(search.search("110101").first)
        XCTAssertEqual(choice.administrativeCode, "110101")
        var legacy = choice
        legacy.id = UUID()
        legacy.administrativeCode = nil
        let restored = try JSONDecoder().decode(SavedLocation.self, from: JSONEncoder().encode(legacy))
        XCTAssertEqual(ChinaBulletinArea.resolve(restored)?.code, "110101")
        var places = SavedPlaces(locations: [restored])
        XCTAssertEqual(places.select(choice)?.id, restored.id)
        XCTAssertEqual(places.selected?.administrativeCode, "110101")
        legacy.latitude += 0.01
        XCTAssertNil(ChinaBulletinArea.resolve(legacy))
        legacy.id = SavedLocation.currentID
        legacy.administrativeCode = "110101"
        XCTAssertNil(ChinaBulletinArea.resolve(legacy))
        var foreign = choice
        foreign.countryCode = "US"
        XCTAssertNil(ChinaBulletinArea.resolve(foreign))
    }

    func testPublicChineseOriginalRequiresExactFeedIdentityAndMatchingCAPArea() throws {
        let area = try XCTUnwrap(ChinaBulletinArea(code: "110000"))
        XCTAssertNotNil(area.priority(for: baseID.prefix(6)))
        let item = try parse(bulletin())
        let results = Provider.bulletins(from: [item, item], for: area, at: now)
        let result = try XCTUnwrap(results.first)
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(result.issueArea, "东城区")
        XCTAssertFalse(String(describing: result).contains("测试气象台"))
        XCTAssertEqual(result.headline, "样本通报")
        XCTAssertEqual(result.body, "测试正文\n\n测试指引")
        XCTAssertNil(result.expires)
        XCTAssertTrue(result.canShow(at: now))
        XCTAssertFalse(result.canShow(at: result.sent.addingTimeInterval(86_400)))
        let other = try parse(bulletin(code: "120101000000"))
        XCTAssertTrue(Provider.bulletins(from: [other], for: area, at: now).isEmpty)
        XCTAssertThrowsError(try parse(bulletin(), id: updateID))
        XCTAssertThrowsError(try parse(bulletin(code: "110101")))
    }

    func testInvalidPrivateStaleAndUnsafeMessagesNeverRender() throws {
        for (before, after) in [("Actual", "Test"), ("Public", "Private"), ("Alert", "Unknown"),
                                ("zh-CN", "en-GB"), ("CPEAS Geographic Code", "Other"),
                                ("cap:1.2", "cap:1.0"), ("<status>Actual</status>", "<status>Actual</status><status>Test</status>")] {
            XCTAssertThrowsError(try parse(bulletin().replacingOccurrences(of: before, with: after)))
        }
        XCTAssertThrowsError(try parse(bulletin(offset: -86_400)))
        XCTAssertThrowsError(try parse(bulletin(offset: 1)))
        XCTAssertThrowsError(try parse(bulletin(expiry: -1_901)))
        XCTAssertThrowsError(try parse("<!DOCTYPE alert [<!ENTITY injected 'sample'>]>" + bulletin()))
        XCTAssertThrowsError(try parse(bulletin() + String(repeating: " ", count: 262_144)))
        XCTAssertThrowsError(try parse(String(repeating: "<node>", count: 28) + bulletin() + String(repeating: "</node>", count: 28)))
    }

    func testCommaBearingSenderReferencesSupersedeOlderItemsEvenIfUpdateHasExpired() throws {
        let area = try XCTUnwrap(ChinaBulletinArea(code: "110101"))
        let item = try parse(bulletin())
        let update = try parse(bulletin(id: updateID, type: "Update", offset: -1_200, replaces: baseID), id: updateID)
        let cancel = try parse(bulletin(id: cancelID, type: "Cancel", offset: -600, replaces: updateID, expiry: -100), id: cancelID)
        XCTAssertEqual(Provider.bulletins(from: [item, update], for: area, at: now).map(\.id), [updateID])
        let latest = Provider.bulletins(from: [item, cancel, update], for: area, at: now)
        XCTAssertEqual(latest.map(\.id), [cancelID])
        XCTAssertTrue(latest.first?.cancelled == true)
        let ended = try parse(bulletin(id: updateID, type: "Update", offset: -1_200, replaces: baseID, expiry: -1), id: updateID)
        XCTAssertTrue(Provider.bulletins(from: [ended, item], for: area, at: now).isEmpty)
        let otherOffice = bulletin(id: cancelID, type: "Cancel", offset: -10, replaces: baseID)
            .replacingOccurrences(of: office, with: "AnotherOffice")
        let unrelated = try parse(otherOffice, id: cancelID)
        XCTAssertEqual(Provider.bulletins(from: [item, unrelated], for: area, at: now).map(\.id), [cancelID])
        let noText = bulletin(id: cancelID, type: "Cancel", offset: -10, replaces: baseID)
            .replacingOccurrences(of: "zh-CN", with: "en-US")
        let withdrawal = try parse(noText, id: cancelID)
        XCTAssertTrue(withdrawal.partial)
        XCTAssertTrue(Provider.bulletins(from: [item, withdrawal], for: area, at: now).isEmpty)
        let shifted = try parse(bulletin(id: updateID, type: "Update", offset: -10, replaces: baseID, code: "120101000000"), id: updateID)
        XCTAssertTrue(Provider.bulletins(from: [item, shifted], for: area, at: now).isEmpty)
    }

    func testFixedHTTPSOriginPathAndFeedDateAreMandatory() throws {
        XCTAssertNotNil(Provider.detailURL(url))
        for (before, after) in [("https:", "http:"), ("https://", "https://user@"), (".com/", ".com.other/"),
                                (".com/", ".com:443/"), (".xml", ".xml?a=1"), (".xml", ".xml#x"),
                                ("cn-cma-xx/", "cn-cma-xx/../"), ("cn-cma-xx/", "cn-cma-xx/%2e%2e/"),
                                ("cn-cma-xx", "other"), ("2026-08-16-", "2026-08-17-"), ("01-100-ff001", "63-100-ff001")] {
            XCTAssertNil(Provider.detailURL(url.replacingOccurrences(of: before, with: after)))
        }
        let feed = rss([(baseID, url), (baseID, url)])
        XCTAssertEqual(try Provider.parseFeed(feed, at: now).items.map(\.id), [baseID])
        XCTAssertThrowsError(try Provider.parseFeed(feed, at: now.addingTimeInterval(3_600)))
        XCTAssertThrowsError(try Provider.parseFeed(rss([(baseID, url), (baseID, url.replacingOccurrences(of: "ff001", with: "ff002"))]), at: now))
        XCTAssertThrowsError(try Provider.parseFeed(rss([(baseID, "https://example.org/notice")]), at: now))
        XCTAssertThrowsError(try Provider.parseFeed(rss([]), at: now))
    }

    func testOnDemandRequestsShareCacheAndNeverSendCoordinates() async throws {
        let detailURL = try XCTUnwrap(URL(string: url))
        let client = FixtureBulletinClient(responses: [Provider.feedURL: rss([(baseID, url)]), detailURL: Data(bulletin().utf8)])
        let instant = now
        let service = Provider(client: client, now: { instant })
        var unknown = WeatherSnapshot.testFixture.location
        unknown.id = SavedLocation.currentID
        let unknownReport = try await service.load(for: unknown)
        XCTAssertNil(unknownReport)
        let before = await client.requests
        XCTAssertTrue(before.isEmpty)
        let area = try XCTUnwrap(ChinaBulletinArea(code: "110000"))
        let report = try await service.load(for: area)
        XCTAssertEqual(report.items.count, 1)
        XCTAssertTrue(report.fresh(at: instant.addingTimeInterval(599)))
        XCTAssertFalse(report.fresh(at: instant.addingTimeInterval(600)))
        let district = try XCTUnwrap(ChinaBulletinArea(code: "110101"))
        let second = try await service.load(for: district)
        XCTAssertEqual(second, report)
        let other = try await service.load(for: XCTUnwrap(ChinaBulletinArea(code: "120000")))
        XCTAssertTrue(other.items.isEmpty)
        XCTAssertFalse(other.partial)
        let requests = await client.requests
        XCTAssertEqual(requests.map(\.url), [Provider.feedURL, detailURL])
        XCTAssertTrue(requests.allSatisfy { $0.url?.query == nil && $0.httpBody == nil && $0.httpMethod == "GET" })
    }

    func testEightCandidateLimitPrioritizesLocalDistrictBeforeOtherIssuers() async throws {
        let own = try XCTUnwrap(URL(string: url))
        var entries: [(String, String)] = []
        var responses: [URL: Data] = [own: Data(bulletin().utf8)]
        for index in 0...8 {
            let id = "11010041600000_2026081611300\(index)"
            let link = url.replacingOccurrences(of: "ff001", with: "ff01\(index)")
            entries.append((id, link))
            responses[try XCTUnwrap(URL(string: link))] = Data(bulletin(id: id, code: "110100000000").utf8)
        }
        entries.append((baseID, url))
        responses[Provider.feedURL] = rss(entries)
        let client = FixtureBulletinClient(responses: responses)
        let instant = now
        let service = Provider(client: client, now: { instant })
        let area = try XCTUnwrap(ChinaBulletinArea(code: "110101"))
        let report = try await service.load(for: area)
        XCTAssertEqual(report.items.count, 8)
        XCTAssertTrue(report.partial)
        XCTAssertTrue(report.items.contains { $0.id == baseID })
        let requests = await client.requests
        XCTAssertEqual(requests.count, 9)
        XCTAssertTrue(requests.contains { $0.url == own })
    }

    func testCacheExpiresAfterTenMinutesWithoutExtendingOnRead() async throws {
        let fixture = FixtureBulletinClient(responses: [
            Provider.feedURL: rss([(baseID, url)]),
            try XCTUnwrap(URL(string: url)): Data(bulletin().utf8)
        ])
        let clock = BulletinClock(now)
        let service = Provider(client: fixture, now: { clock.now })
        let area = try XCTUnwrap(ChinaBulletinArea(code: "110000"))
        let initial = try await service.load(for: area)
        clock.advance(599)
        let cached = try await service.load(for: area)
        XCTAssertEqual(cached.checkedAt, initial.checkedAt)
        clock.advance(1)
        let refreshed = try await service.load(for: area)
        XCTAssertEqual(refreshed.checkedAt, clock.now)
        let requests = await fixture.requests
        XCTAssertEqual(requests.count, 4)
    }

    func testSentAndEffectiveAreDistinctAndWithdrawnNoticeCannotBeRevived() throws {
        let area = try XCTUnwrap(ChinaBulletinArea(code: "110101"))
        let prior = try parse(bulletin())
        let future = bulletin(id: updateID, type: "Update", offset: -10, replaces: baseID)
            .replacingOccurrences(of: "<effective>\(date(-10))", with: "<effective>\(date(30))")
        let update = try parse(future, id: updateID)
        XCTAssertTrue(Provider.bulletins(from: [prior, update], for: area, at: now).isEmpty)
        let items = Provider.bulletins(from: [prior, update], for: area, at: now.addingTimeInterval(30))
        XCTAssertEqual(items.first?.sent, now.addingTimeInterval(-10))
        XCTAssertEqual(items.first?.effective, now.addingTimeInterval(30))
        let noEffective = bulletin().replacingOccurrences(of: "<effective>\(date(-1_800))</effective>", with: "")
        let notice = try parse(noEffective)
        XCTAssertEqual(notice.content?.sent, notice.content?.effective)
    }

    func testFailedDetailIsNotInterpretedAsAnEmptyResult() async throws {
        let fixture = FixtureBulletinClient(responses: [Provider.feedURL: rss([(baseID, url)])])
        let instant = now
        let service = Provider(client: fixture, now: { instant })
        let area = try XCTUnwrap(ChinaBulletinArea(code: "110000"))
        do {
            _ = try await service.load(for: area)
            XCTFail("An unavailable detail must remain unavailable")
        } catch WeatherProviderError.invalidResponse {}
    }
}

private actor FixtureBulletinClient: HTTPClient {
    private let responses: [URL: Data]
    private(set) var requests: [URLRequest] = []
    init(responses: [URL: Data]) { self.responses = responses }

    func data(for request: URLRequest) async throws -> Data {
        requests.append(request)
        guard let url = request.url, let result = responses[url] else { throw URLError(.notConnectedToInternet) }
        return result
    }
}

private final class BulletinClock: Sendable {
    private let instant: Mutex<Date>
    init(_ date: Date) { instant = Mutex(date) }
    var now: Date { instant.withLock { $0 } }
    func advance(_ amount: TimeInterval) { instant.withLock { $0 = $0.addingTimeInterval(amount) } }
}
