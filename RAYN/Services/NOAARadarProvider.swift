import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(FoundationXML)
import FoundationXML
#endif

enum RadarTileKind: String, Codable { case xyz, wms }
enum RadarPalette: String, Codable { case universalBlue, reflectivity }

/// Metadata belongs to the provider; the renderer only resolves a request.
struct RadarTileDescriptor: Codable, Equatable {
    var kind: RadarTileKind
    var urlTemplate: String
    var maximumZoom: Int
    var palette: RadarPalette
    var legendURLString: String? = nil
    // A 256-pixel tile covers only 128 points at 2×. Older snapshots
    // omit this field and retain their original 256-pixel geometry.
    var tilePixels: Int? = nil
}

enum RadarTileURL {
    static func resolve(_ template: String, z: Int, x: Int, y: Int, scale: Int = 1) -> URL? {
        guard (0...20).contains(z), (0..<(1 << z)).contains(x), (0..<(1 << z)).contains(y) else { return nil }
        var result = template
        if template.contains("{bbox}") || template.contains("%7Bbbox%7D") {
            let halfWorld = 20_037_508.342789244
            let span = halfWorld * 2 / Double(1 << z)
            let west = -halfWorld + Double(x) * span
            let north = halfWorld - Double(y) * span
            // WMS 1.3 + EPSG:3857 uses x/y axis order, unlike EPSG:4326.
            let bbox = [west, north - span, west + span, north].map { String($0) }.joined(separator: ",")
            result = result.replacingOccurrences(of: "{bbox}", with: bbox)
                .replacingOccurrences(of: "%7Bbbox%7D", with: bbox)
        } else {
            result = result.replacingOccurrences(of: "{z}", with: String(z))
                .replacingOccurrences(of: "{x}", with: String(x))
                .replacingOccurrences(of: "{y}", with: String(y))
        }
        result = result.replacingOccurrences(of: "{scale}", with: String(scale))
        guard !result.contains("{"), !result.contains("}"),
              !result.localizedCaseInsensitiveContains("%7b"), !result.localizedCaseInsensitiveContains("%7d"),
              let url = URL(string: result), url.scheme == "https",
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil else { return nil }
        return url
    }
}

struct NOAARadarProvider: RadarProvider {
    static let endpoint = "https://opengeo.ncep.noaa.gov/geoserver/conus/conus_bref_qcd/ows"
    let httpClient: HTTPClient
    let now: @Sendable () -> Date
    var dataAttributions: [DataAttribution] { [.nws] }

    init(httpClient: HTTPClient = URLSessionHTTPClient(), now: @escaping @Sendable () -> Date = { Date() }) {
        self.httpClient = httpClient
        self.now = now
    }

    func fetchRadar(for location: SavedLocation) async throws -> RadarSnapshot {
        guard USWeatherCoverage.includesCONUS(location) else { return .unavailable }
        let url = URL(string: Self.endpoint + "?service=WMS&request=GetCapabilities&version=1.3.0")!
        let data = try await httpClient.data(for: URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12))
        try Task.checkCancellation()
        return try Self.parseCapabilities(data, at: now())
    }

    static func parseCapabilities(_ data: Data, at now: Date) throws -> RadarSnapshot {
        guard data.count <= 4 * 1_024 * 1_024 else { throw WeatherProviderError.invalidResponse }
        let delegate = CapabilitiesParser()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.shouldProcessNamespaces = true
        parser.delegate = delegate
        guard parser.parse(), let selection = delegate.selection else {
            throw WeatherProviderError.invalidResponse
        }
        let layer = selection.name
        let dates = try advertisedTimes(selection.time, at: now)
        var legend = URLComponents(string: endpoint)!
        legend.queryItems = [
            URLQueryItem(name: "service", value: "WMS"),
            URLQueryItem(name: "request", value: "GetLegendGraphic"),
            URLQueryItem(name: "version", value: "1.3.0"),
            URLQueryItem(name: "format", value: "image/png"),
            URLQueryItem(name: "layer", value: layer)
        ]
        let frames = dates.map { date -> RadarFrame in
            var components = URLComponents(string: endpoint)!
            components.queryItems = [
                URLQueryItem(name: "service", value: "WMS"),
                URLQueryItem(name: "request", value: "GetMap"),
                URLQueryItem(name: "version", value: "1.3.0"),
                URLQueryItem(name: "layers", value: layer),
                URLQueryItem(name: "styles", value: ""),
                URLQueryItem(name: "crs", value: "EPSG:3857"),
                URLQueryItem(name: "bbox", value: "{bbox}"),
                URLQueryItem(name: "width", value: "512"),
                URLQueryItem(name: "height", value: "512"),
                URLQueryItem(name: "format", value: "image/png"),
                URLQueryItem(name: "transparent", value: "true"),
                URLQueryItem(name: "time", value: Self.frameTime(date))
            ]
            let template = components.string!
            var frame = RadarFrame(timestamp: Int(date.timeIntervalSince1970),
                                   tileURLTemplate: template, source: "NOAA / NWS")
            frame.tileDescriptor = RadarTileDescriptor(kind: .wms, urlTemplate: template,
                                                       maximumZoom: 7, palette: .reflectivity,
                                                       legendURLString: legend.string, tilePixels: 512)
            return frame
        }
        guard !frames.isEmpty else { return .unavailable }
        return RadarSnapshot(frames: frames, selectedIndex: frames.count - 1, isAvailable: true, message: nil)
    }

    private static func frameTime(_ date: Date) -> String {
        if date.timeIntervalSince1970.truncatingRemainder(dividingBy: 1) == 0 { return date.ISO8601Format() }
        return Date.ISO8601FormatStyle(includingFractionalSeconds: true).format(date)
    }

    /// Sample *advertised* instants across the complete two-hour window.
    /// Do not expand an arbitrarily dense server interval into a large array.
    static func advertisedTimes(_ value: String, at now: Date) throws -> [Date] {
        var dates: [Int: Date] = [:]
        let cutoff = now.addingTimeInterval(-7200)
        func remember(_ date: Date) {
            guard (cutoff...now).contains(date) else { return }
            // RadarFrame IDs use epoch seconds. Keep the last actual instant
            // if the service advertises multiple subsecond revisions.
            let key = Int(date.timeIntervalSince1970)
            dates[key] = max(dates[key] ?? date, date)
        }
        for item in value.split(separator: ",", omittingEmptySubsequences: false) {
            let parts = item.split(separator: "/", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            if parts.count == 1, let date = ProviderDate.parse(parts[0]) {
                remember(date)
            } else if parts.count == 3, let start = ProviderDate.parse(parts[0]),
                      let end = ProviderDate.parse(parts[1]), start <= end,
                      let step = duration(parts[2]), step >= 1 {
                let first = max(0, ceil(cutoff.timeIntervalSince(start) / step))
                let last = floor(min(end, now).timeIntervalSince(start) / step)
                guard last >= first else { continue }
                for offset in samples(Int(last - first) + 1) {
                    remember(start.addingTimeInterval((first + Double(offset)) * step))
                }
            } else {
                throw WeatherProviderError.invalidResponse
            }
        }
        let sorted = dates.values.sorted()
        return samples(sorted.count).map { sorted[$0] }
    }

    private static func samples(_ count: Int) -> [Int] {
        guard count > 13 else { return Array(0..<count) }
        // At most 7,201 advertised seconds fit the two-hour window. Round
        // half steps up so playback agrees with the browser's Math.round.
        let last = count - 1
        return (0...12).map { position in (position * last + 6) / 12 }
    }

    private static func duration(_ value: String) -> TimeInterval? {
        guard value.hasPrefix("PT") else { return nil }
        var number = "", total = 0.0, previousScale = 86400.0
        for character in value.dropFirst(2) {
            if character.isNumber || character == "." { number.append(character); continue }
            guard number.first?.isNumber == true, number.last?.isNumber == true,
                  let amount = Double(number), amount.isFinite, amount >= 0 else { return nil }
            let scale: Double
            switch character {
            case "H": scale = 3600
            case "M": scale = 60
            case "S": scale = 1
            default: return nil
            }
            guard scale < previousScale else { return nil }
            previousScale = scale
            total += amount * scale
            number = ""
        }
        return number.isEmpty && total > 0 && total.isFinite ? total : nil
    }
}

/// CRS and time dimensions are inherited down the WMS layer tree. A
/// sibling's extent or a nested Style/Name never describes this product.
private final class CapabilitiesParser: NSObject, XMLParserDelegate {
    private struct Layer {
        let depth: Int
        var name = ""
        var mercator: Bool
        var time: String?
    }

    private var depth = 0
    private var layers: [Layer] = []
    private var text: String?
    private(set) var selection: (name: String, time: String)?

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes: [String: String]) {
        depth += 1
        guard depth <= 64 else { parser.abortParsing(); return }
        if elementName == "Layer" {
            let parent = layers.last
            layers.append(Layer(depth: depth, mercator: parent?.mercator ?? false, time: parent?.time))
            return
        }
        guard let layer = layers.last, depth == layer.depth + 1 else { return }
        switch elementName {
        case "Name", "CRS", "SRS": text = ""
        case "Dimension", "Extent": text = attributes["name"]?.lowercased() == "time" ? "" : nil
        default: text = nil
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text?.append(string) }

    func parser(_ parser: XMLParser, foundCDATA data: Data) {
        text?.append(String(decoding: data, as: UTF8.self))
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        defer { depth -= 1 }
        if elementName == "Layer" {
            guard let layer = layers.popLast(), selection == nil,
                  layer.name == "conus_bref_qcd" || layer.name == "conus:conus_bref_qcd",
                  layer.mercator, let time = layer.time, !time.isEmpty else { return }
            selection = (layer.name, time)
            return
        }
        guard let index = layers.indices.last, depth == layers[index].depth + 1, let raw = text else { return }
        text = nil
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        switch elementName {
        case "Name": layers[index].name = value
        case "CRS", "SRS":
            if value.split(whereSeparator: { $0.isWhitespace }).contains("EPSG:3857") { layers[index].mercator = true }
        case "Dimension", "Extent": layers[index].time = value
        default: break
        }
    }
}

struct RegionalRadarProvider: RadarProvider {
    let official: RadarProvider
    let global: RadarProvider
    init(official: RadarProvider = NOAARadarProvider(), global: RadarProvider = RainViewerRadarProvider()) {
        self.official = official
        self.global = global
    }
    var dataAttributions: [DataAttribution] { DataAttribution.unique(official.dataAttributions + global.dataAttributions) }
    func fetchRadar(for location: SavedLocation) async throws -> RadarSnapshot {
        if USWeatherCoverage.includesCONUS(location) {
            do {
                let result = try await official.fetchRadar(for: location)
                try Task.checkCancellation()
                if result.isAvailable, !result.frames.isEmpty { return result }
            } catch is CancellationError { throw CancellationError() }
            catch { /* Whole-source fallback; frames are never blended. */ }
        }
        try Task.checkCancellation()
        return try await global.fetchRadar(for: location)
    }
}
