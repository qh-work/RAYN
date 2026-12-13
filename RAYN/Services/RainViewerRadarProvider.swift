import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct RainViewerRadarProvider: RadarProvider {
    private let httpClient: HTTPClient
    private let now: @Sendable () -> Date
    let dataAttributions: [DataAttribution] = [.rainViewer]

    init(httpClient: HTTPClient = URLSessionHTTPClient(), now: @escaping @Sendable () -> Date = { Date() }) {
        self.httpClient = httpClient
        self.now = now
    }

    func fetchRadar(for location: SavedLocation) async throws -> RadarSnapshot {
        guard let url = URL(string: "https://api.rainviewer.com/public/weather-maps.json") else {
            throw WeatherProviderError.invalidURL
        }
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        let data = try await httpClient.data(for: request)
        try Task.checkCancellation()
        return try Self.parse(data, at: now())
    }

    /// The global feed advertises a tile host and an opaque path per
    /// observation. A path is never inferred from the advertised time.
    static func parse(_ data: Data, at now: Date) throws -> RadarSnapshot {
        guard data.count <= 1_024 * 1_024 else { throw WeatherProviderError.invalidResponse }
        let payload = try JSONDecoder().decode(RainViewerPayload.self, from: data)
        guard let origin = URLComponents(string: payload.host),
              origin.scheme?.lowercased() == "https",
              let host = origin.host?.lowercased(), origin.percentEncodedHost?.lowercased() == host,
              validHost(host),
              origin.user == nil, origin.password == nil, origin.port == nil || origin.port == 443,
              origin.percentEncodedPath.isEmpty || origin.percentEncodedPath == "/",
              origin.query == nil, origin.fragment == nil else {
            throw WeatherProviderError.invalidResponse
        }

        let latest = min(Int(now.timeIntervalSince1970), payload.generated ?? Int.max)
        let cutoff = Int(now.timeIntervalSince1970) - 7200
        var byTime: [Int: RadarFrame] = [:]
        var malformed = false
        for item in payload.radar.past {
            guard let timestamp = item.time, timestamp > 0,
                  let path = item.path, validPath(path) else {
                malformed = true
                continue
            }
            guard timestamp >= cutoff, timestamp <= latest else { continue }
            let template = "https://\(host)\(path)/512/{z}/{x}/{y}/2/1_0.png"
            var frame = RadarFrame(timestamp: timestamp, tilePath: path,
                                   tileURLTemplate: template, source: "RainViewer")
            frame.tileDescriptor = RadarTileDescriptor(kind: .xyz, urlTemplate: template,
                                                        maximumZoom: 7, palette: .universalBlue, tilePixels: 512)
            byTime[timestamp] = frame
        }
        let frames = Array(byTime.values.sorted { $0.timestamp < $1.timestamp }.suffix(13))
        if frames.isEmpty {
            if malformed { throw WeatherProviderError.invalidResponse }
            return .unavailable
        }
        return RadarSnapshot(frames: frames, selectedIndex: frames.count - 1, isAvailable: true, message: nil)
    }

    private static func validHost(_ host: String) -> Bool {
        guard host.utf8.count <= 253, host == "rainviewer.com" || host.hasSuffix(".rainviewer.com") else {
            return false
        }
        return host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { label in
            (1...63).contains(label.utf8.count) && label.first != "-" && label.last != "-"
                && label.utf8.allSatisfy { $0 == 45 || (48...57).contains($0) || (97...122).contains($0) }
        }
    }

    private static func validPath(_ path: String) -> Bool {
        let prefix = "/v2/radar/"
        guard path.hasPrefix(prefix) else { return false }
        let token = path.dropFirst(prefix.count)
        return (1...128).contains(token.utf8.count) && token.utf8.allSatisfy {
            switch $0 {
            case 48...57, 65...90, 97...122, 45, 95: return true
            default: return false
            }
        }
    }
}

private struct RainViewerPayload: Decodable {
    let host: String
    let generated: Int?
    let radar: Radar

    struct Radar: Decodable {
        let past: [Frame]
    }

    struct Frame: Decodable {
        let time: Int?
        let path: String?
    }
}
