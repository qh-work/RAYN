import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Match only explicit administrative selections. A GPS position or a
/// similar name cannot identify the office or the area a bulletin covers.
struct ChinaBulletinArea: Hashable, Sendable {
    let code: String

    init?(code: String) {
        guard [6, 9].contains(code.utf8.count), code.utf8.allSatisfy({ (48...57).contains($0) }),
              let province = Int(code.prefix(2)),
              [11...15, 21...23, 31...37, 41...46, 50...54, 61...65].contains(where: { $0.contains(province) }) else {
            return nil
        }
        let district = String(code.prefix(6))
        if district.hasSuffix("0000"), !["110000", "120000", "310000", "500000"].contains(district) { return nil }
        self.code = code
    }

    static func includes(_ location: SavedLocation) -> Bool {
        if let country = SavedLocation.normalizedCountryCode(location.countryCode) { return country == "CN" }
        return location.timezoneIdentifier == "Asia/Shanghai" || location.timezoneIdentifier == "Asia/Urumqi"
    }

    static func resolve(_ location: SavedLocation) -> Self? {
        guard includes(location), location.id != SavedLocation.currentID,
              location.hasValidCoordinates else { return nil }
        if let code = location.administrativeCode { return Self(code: code) }
        // Existing presets predate administrative codes.
        switch (location.latitude, location.longitude) {
        case (39.9042, 116.4074): return Self(code: "110000")
        case (31.2304, 121.4737): return Self(code: "310000")
        case (30.2741, 120.1551): return Self(code: "330100")
        case (22.5431, 114.0579): return Self(code: "440300")
        default:
            guard let code = ChinaPlaceSearch.bundled.legacyCode(for: location) else { return nil }
            return Self(code: code)
        }
    }

    /// Issuer codes only select candidate files. A CAP area must pass
    /// the same hierarchy check again, even for a matching district office.
    func priority(for agency: Substring) -> Int? {
        let district = code.prefix(6)
        let province = code.prefix(2)
        if agency == district { return 0 }
        if agency == district.prefix(4) + "00" { return 1 }
        if agency == province + "0000" { return 2 }
        guard district.hasSuffix("00") else { return nil }
        let prefix = district.hasSuffix("0000") ? province : district.prefix(4)
        return agency.hasPrefix(prefix) ? 3 : nil
    }

    func matches(_ geocode: String) -> Bool {
        guard geocode.utf8.count == 12, geocode.utf8.allSatisfy({ (48...57).contains($0) }),
              priority(for: geocode.prefix(6)) != nil else { return false }
        // A town can receive a district-wide bulletin or its own town notice.
        if code.utf8.count == 9, geocode.hasPrefix(code.prefix(6)) {
            return geocode.hasSuffix("000000") || geocode.hasPrefix(code)
        }
        return true
    }
}

/// A recent CMA publication is never counted as an active warning. Many
/// official records have no expiry. Districts retain their published names.
struct ChinaBulletin: Identifiable, Equatable, Sendable {
    let id: String
    var issueArea: String
    let cancelled: Bool
    let rank: Int
    let headline: String
    let body: String
    let sent: Date
    let effective: Date
    let expires: Date?

    func canShow(at date: Date) -> Bool {
        (0..<86_400).contains(date.timeIntervalSince(sent)) &&
            (0..<86_400).contains(date.timeIntervalSince(effective)) &&
            (cancelled || (expires.map { date < $0 } ?? true))
    }
}

struct ChinaBulletinReport: Equatable, Sendable {
    let items: [ChinaBulletin]
    let checkedAt: Date
    let published: Date
    let partial: Bool

    func fresh(at date: Date) -> Bool {
        (0..<600).contains(date.timeIntervalSince(checkedAt)) && date.timeIntervalSince(published) < 3_600
    }
}

/// The country feed is shared across selections for ten minutes. Fetch only
/// a few candidate CAP messages on demand. The network layer receives fixed
/// WMO URLs, never a location, coordinate, name or search query.
actor ChinaBulletinProvider {
    static let shared = ChinaBulletinProvider()
    static let feedURL = URL(string: "https://alert-feed-worldweather-org.s3.amazonaws.com/cn-cma-xx/rss.xml")!
    private static let limit = 8
    private let client: any HTTPClient
    private let now: @Sendable () -> Date
    private var cache: Feed?
    private var details: [URL: Message] = [:]

    init(client: (any HTTPClient)? = nil, now: @escaping @Sendable () -> Date = { Date() }) {
        if let client {
            self.client = client
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.httpCookieStorage = nil
            configuration.urlCredentialStorage = nil
            configuration.urlCache = nil
            configuration.timeoutIntervalForResource = 12
            let session = URLSession(configuration: configuration, delegate: NoRedirect(), delegateQueue: nil)
            self.client = URLSessionHTTPClient(session: session)
        }
        self.now = now
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private func fetch(_ url: URL) async throws -> Data {
        try Task.checkCancellation()
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        request.setValue("application/xml, application/rss+xml, text/xml", forHTTPHeaderField: "Accept")
        let data = try await client.data(for: request)
        try Task.checkCancellation()
        return data
    }

    func load(for location: SavedLocation) async throws -> ChinaBulletinReport? {
        guard let area = ChinaBulletinArea.resolve(location) else { return nil }
        return try await load(for: area)
    }

    func load(for area: ChinaBulletinArea) async throws -> ChinaBulletinReport {
        try await withThrowingTaskGroup(of: ChinaBulletinReport.self) { group in
            group.addTask { try await self.lookup(area) }
            group.addTask {
                try await Task.sleep(for: .seconds(18))
                throw URLError(.timedOut)
            }
            defer { group.cancelAll() }
            guard let result = try await group.next() else { throw CancellationError() }
            return result
        }
    }

    private func lookup(_ area: ChinaBulletinArea) async throws -> ChinaBulletinReport {
        let date = now()
        let feed: Feed
        if let cache, (0..<600).contains(date.timeIntervalSince(cache.checkedAt)),
           date.timeIntervalSince(cache.published) < 3_600 {
            feed = cache
        } else {
            let data = try await fetch(Self.feedURL)
            feed = try Self.parseFeed(data, at: now())
            try Task.checkCancellation()
            cache = feed
            details.removeAll()
        }

        let matchedAt = now()
        var partial = feed.full && (feed.items.last?.date ?? .distantPast) > matchedAt.addingTimeInterval(-86_400)
        var matches: [(order: Int, item: Candidate)] = []
        for item in feed.items {
            guard matchedAt.timeIntervalSince(item.date) < 86_400 else { break }
            guard let priority = area.priority(for: item.id.prefix(6)) else { continue }
            if item.date > matchedAt { partial = true }
            else { matches.append((priority, item)) }
        }
        partial = partial || matches.count > Self.limit
        // Preserve newest-first ordering within each priority.
        let selected = matches.sorted { $0.order < $1.order }.prefix(Self.limit)
        var verified: [Message] = []
        for first in stride(from: 0, to: selected.count, by: 4) {
            try Task.checkCancellation()
            let batch = selected[first..<min(first + 4, selected.count)]
            await withTaskGroup(of: Message?.self) { group in
                for entry in batch {
                    group.addTask { try? await self.detail(entry.item, checkedAt: feed.checkedAt) }
                }
                for await message in group {
                    if let message {
                        verified.append(message)
                        partial = partial || message.partial
                    } else { partial = true }
                }
            }
        }
        try Task.checkCancellation()
        guard !verified.isEmpty || matches.isEmpty else { throw WeatherProviderError.invalidResponse }
        let items = Self.bulletins(from: verified, for: area, at: now())
        return ChinaBulletinReport(items: items, checkedAt: feed.checkedAt, published: feed.published, partial: partial)
    }

    private func detail(_ item: Candidate, checkedAt: Date) async throws -> Message {
        if let stored = details[item.url], stored.id == item.id { return stored }
        let data = try await fetch(item.url)
        let message = try Self.parseMessage(data, identifier: item.id, at: now())
        if cache?.checkedAt == checkedAt {
            if details.count >= 64, let first = details.keys.first { details.removeValue(forKey: first) }
            details[item.url] = message
        }
        return message
    }
}

extension ChinaBulletinProvider {
    struct Feed: Sendable {
        let checkedAt: Date
        let published: Date
        let items: [Candidate]
        let full: Bool
    }

    struct Candidate: Sendable {
        let id: String
        let date: Date
        let url: URL
    }

    static func detailURL(_ string: String) -> URL? {
        // A complete ASCII allowlist rules out credentials, alternate ports,
        // query strings, path traversal, escapes and cross-origin redirects.
        let pattern = #"^https://alert-hub-hko\.s3\.amazonaws\.com/cn-cma-xx/([0-9]{4})/([0-9]{2})/([0-9]{2})/([0-9]{2})/([0-9]{2})/\1-\2-\3-\4-\5-[0-5][0-9]-[0-9]{3}-[a-f0-9]{5}\.xml\z"#
        guard string.utf8.count < 180, string.range(of: pattern, options: .regularExpression) != nil,
              let filename = string.split(separator: "/").last else { return nil }
        let timestamp = filename.prefix(10) + "T" + filename.dropFirst(11).prefix(8).replacingOccurrences(of: "-", with: ":") + "Z"
        guard ProviderDate.parse(String(timestamp)) != nil else { return nil }
        return URL(string: string)
    }

    private static func validIdentifier(_ value: String) -> Bool {
        value.utf8.count == 29 && value.range(of: #"^[0-9]{14}_[0-9]{14}\z"#, options: .regularExpression) != nil
    }

    static func parseFeed(_ data: Data, at now: Date) throws -> Feed {
        let root = try BulletinXML.read(data, maxBytes: 2 * 1_024 * 1_024)
        let rfcDate = DateFormatter()
        rfcDate.locale = Locale(identifier: "en_US_POSIX")
        rfcDate.timeZone = .gmt
        rfcDate.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        guard root.name == "rss", let channel = root.child("channel"),
              let publication = channel.value("pubDate").flatMap(rfcDate.date(from:)),
              (-300..<3_600).contains(now.timeIntervalSince(publication)) else {
            throw WeatherProviderError.invalidResponse
        }
        let entries = channel.all("item")
        guard (1...2_000).contains(entries.count) else { throw WeatherProviderError.invalidResponse }
        var unique: [String: Candidate] = [:]
        for item in entries {
            guard let id = item.value("guid"), validIdentifier(id),
                  let date = item.value("pubDate").flatMap(rfcDate.date(from:)) ?? ProviderDate.parse(item.value("date")),
                  date.timeIntervalSince(publication) <= 300,
                  let url = item.value("link").flatMap(detailURL),
                  unique[id] == nil || unique[id]?.url == url else { throw WeatherProviderError.invalidResponse }
            unique[id] = Candidate(id: id, date: date, url: url)
        }
        let items = unique.values.sorted { $0.date == $1.date ? $0.id < $1.id : $0.date > $1.date }
        guard let first = items.first, now.timeIntervalSince(first.date) < 86_400 else {
            throw WeatherProviderError.invalidResponse
        }
        return Feed(checkedAt: now, published: publication, items: items, full: entries.count >= 1_000)
    }

    struct Message: Sendable {
        let id: String
        let replaces: Set<String>
        let regions: [String: String]
        let content: ChinaBulletin?
        let partial: Bool
    }

    static func parseMessage(_ data: Data, identifier: String, at now: Date) throws -> Message {
        let root = try BulletinXML.read(data, maxBytes: 256 * 1_024)
        guard root.name == "alert", root.namespace == "urn:oasis:names:tc:emergency:cap:1.2",
              validIdentifier(identifier), root.value("identifier") == identifier,
              let sent = ProviderDate.parse(root.value("sent")), (0..<86_400).contains(now.timeIntervalSince(sent)),
              root.value("status") == "Actual", root.value("scope") == "Public",
              let type = root.value("msgType"), ["Alert", "Update", "Cancel"].contains(type) else {
            throw WeatherProviderError.invalidResponse
        }
        var replaces = Set<String>()
        if type != "Alert", let references = root.value("references") {
            // Multiple authorities can process the same notice. The sender
            // may contain commas and the date may be the cancellation date.
            // Only a complete, comma-delimited bulletin identifier is stable.
            for part in references.split(separator: ",", omittingEmptySubsequences: false).dropFirst().dropLast() {
                let target = String(part)
                guard target != identifier else { throw WeatherProviderError.invalidResponse }
                if validIdentifier(target) { replaces.insert(target) }
            }
        }

        let sections = root.all("info").filter { $0.value("language") == "zh-CN" }
        // An update or withdrawal can retire a previous edition without
        // supplying a Chinese text that is safe to display.
        if sections.isEmpty && !replaces.isEmpty {
            return Message(id: identifier, replaces: replaces, regions: [:], content: nil, partial: true)
        }
        guard sections.count == 1, let info = sections.first,
              let headline = info.value("headline"), let description = info.value("description") else {
            throw WeatherProviderError.invalidResponse
        }
        let effective: Date
        if info.all("effective").isEmpty { effective = sent }
        else if let date = ProviderDate.parse(info.value("effective")) { effective = date }
        else { throw WeatherProviderError.invalidResponse }
        let expires = ProviderDate.parse(info.value("expires"))
        if !info.all("expires").isEmpty {
            guard let expires, expires > effective else { throw WeatherProviderError.invalidResponse }
        }
        var regions: [String: String] = [:]
        for area in info.all("area") {
            guard let name = area.value("areaDesc") else { throw WeatherProviderError.invalidResponse }
            for geocode in area.all("geocode") where geocode.value("valueName") == "CPEAS Geographic Code" {
                guard let code = geocode.value("value"), code.utf8.count == 12,
                      code.utf8.allSatisfy({ (48...57).contains($0) }) else { throw WeatherProviderError.invalidResponse }
                regions[code] = name
            }
        }
        guard !regions.isEmpty else { throw WeatherProviderError.invalidResponse }
        // SenderName can be an operator name or an internal signing account.
        // Keep the authority's original headline, description and instructions.
        let body = [description, info.value("instruction")].compactMap { $0 }.joined(separator: "\n\n")
        let ranks = ["Unknown", "Minor", "Moderate", "Severe", "Extreme"]
        let rank = type == "Cancel" ? 0 : ranks.firstIndex(of: info.value("severity") ?? "") ?? 0
        let bulletin = ChinaBulletin(id: identifier, issueArea: "", cancelled: type == "Cancel", rank: rank,
                                     headline: headline, body: body, sent: sent, effective: effective, expires: expires)
        return Message(id: identifier, replaces: replaces, regions: regions, content: bulletin,
                       partial: type != "Alert" && replaces.isEmpty)
    }

    static func bulletins(from messages: [Message], for area: ChinaBulletinArea, at now: Date) -> [ChinaBulletin] {
        // Apply references first. A later update might exclude this district,
        // start later or have expired. None should revive a superseded notice.
        let superseded = Set(messages.flatMap(\.replaces))
        var seen = Set<String>()
        var results: [ChinaBulletin] = []
        for message in messages {
            guard var item = message.content, !superseded.contains(item.id), item.canShow(at: now),
                  seen.insert(item.id).inserted else { continue }
            let names = Set(message.regions.compactMap { area.matches($0.key) ? $0.value : nil })
            guard !names.isEmpty else { continue }
            item.issueArea = names.sorted().joined(separator: "、")
            results.append(item)
        }
        return results.sorted {
            if $0.rank != $1.rank { return $0.rank > $1.rank }
            if $0.effective != $1.effective { return $0.effective > $1.effective }
            return $0.id < $1.id
        }
    }
}

/// A small, depth-limited XML reader. DTDs and entities are rejected before
/// parsing. Only direct children in the right namespace supply CAP fields.
private final class BulletinXML: NSObject, XMLParserDelegate {
    final class Node {
        let name: String
        let namespace: String
        var content = ""
        var children: [Node] = []
        init(name: String, namespace: String) {
            self.name = name
            self.namespace = namespace
        }

        func all(_ key: String) -> [Node] {
            let expected = key == "date" ? "http://purl.org/dc/elements/1.1/" : namespace
            return children.filter { $0.name == key && $0.namespace == expected }
        }

        func child(_ key: String) -> Node? {
            let nodes = all(key)
            return nodes.count == 1 ? nodes.first : nil
        }

        func value(_ key: String) -> String? {
            guard let node = child(key), node.children.isEmpty else { return nil }
            let value = node.content.trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? nil : value
        }
    }

    private var stack: [Node] = []
    private var root: Node?
    private var count = 0

    static func read(_ data: Data, maxBytes: Int) throws -> Node {
        guard data.count <= maxBytes, !data.contains(0), let xml = String(data: data, encoding: .utf8),
              !xml.contains("<!DOCTYPE"), !xml.contains("<!ENTITY") else { throw WeatherProviderError.invalidResponse }
        let reader = BulletinXML()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        guard parser.parse(), parser.parserError == nil, reader.stack.isEmpty, let root = reader.root else {
            throw WeatherProviderError.invalidResponse
        }
        return root
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        count += 1
        guard stack.count < 24, count <= 32_000 else { return parser.abortParsing() }
        let node = Node(name: name, namespace: namespaceURI ?? "")
        if let parent = stack.last { parent.children.append(node) } else { root = node }
        stack.append(node)
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { stack.last?.content.append(string) }
    func parser(_ parser: XMLParser, foundCDATA data: Data) {
        guard let text = String(data: data, encoding: .utf8) else { return parser.abortParsing() }
        stack.last?.content.append(text)
    }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        guard stack.last?.name == name else { return parser.abortParsing() }
        stack.removeLast()
    }
}
