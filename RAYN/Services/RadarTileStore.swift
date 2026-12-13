import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// One monotonic deadline per service. A busy host must not block another
/// source, and a late response must not shorten an existing Retry-After.
struct RadarRequestPacing {
    typealias Instant = ContinuousClock.Instant
    private var deadlines: [String: Instant] = [:]

    func deadline(for url: URL) -> Instant? { deadlines[Self.service(url)] }

    mutating func reserve(_ url: URL, at now: Instant) {
        let key = Self.service(url)
        // 680 ms between starts across *all* RainViewer tile hosts keeps
        // this app below 90/min. Other clients may share the external IP.
        let spacing = Duration.milliseconds(key == "rainviewer.com" ? 680 : 100)
        deferUntil(now.advanced(by: spacing), key: key)
    }

    mutating func backOff(_ url: URL, seconds: TimeInterval, at now: Instant) {
        // Protect Duration against a malformed, overflowing response header.
        let delay = min(max(seconds.isFinite ? seconds : 60, 1), 1_000_000_000)
        deferUntil(now.advanced(by: .seconds(delay)), key: Self.service(url))
    }

    private mutating func deferUntil(_ new: Instant, key: String) {
        deadlines[key] = max(new, deadlines[key] ?? new)
    }

    private static func service(_ url: URL) -> String {
        let host = (url.host ?? "").lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return host.hasSuffix(".rainviewer.com") ? "rainviewer.com" : host
    }
}

/// All MapKit overlays share these compressed PNGs and the same four slots.
/// Waiters have individual continuations. Cancelling one draw immediately
/// releases that draw, even while another overlay still needs the tile.
actor RadarTileStore {
    static let shared = RadarTileStore()
    private static let maximumDownloads = 4
    private typealias Waiter = CheckedContinuation<Data, Error>

    private struct Flight {
        let id = UUID()
        var waiters: [UUID: Waiter]
        var task: Task<Void, Never>?
    }

    private var flights: [URL: Flight] = [:]
    private var pending: [URL] = []
    private var pacing = RadarRequestPacing()
    private var active = 0
    private var wake: Task<Void, Never>?
    private var deadline: ContinuousClock.Instant?
    private let cache = NSCache<NSURL, NSData>()
    private let transport: @Sendable (URLRequest) async throws -> (Data, URLResponse)

    // Retain a single connection pool even when a temporary store (e.g.
    // a provider check) releases its final tile as URLSession winds down.
    private static let tileSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpMaximumConnectionsPerHost = RadarTileStore.maximumDownloads
        configuration.timeoutIntervalForRequest = 12
        return URLSession(configuration: configuration)
    }()

    init(transport: (@Sendable (URLRequest) async throws -> (Data, URLResponse))? = nil) {
        cache.totalCostLimit = 32 * 1_024 * 1_024
        // Transparent PNGs can be tiny. Bound their URL/object overhead
        // too, while leaving room for all 13 frames of a 4K viewport.
        cache.countLimit = 512
        self.transport = transport ?? { try await RadarTileStore.tileSession.data(for: $0) }
    }

    func data(for url: URL) async throws -> Data {
        try Task.checkCancellation()
        if let data = cache.object(forKey: url as NSURL) { return data as Data }
        let id = UUID()
        let data: Data = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { waiter in
                guard !Task.isCancelled else {
                    waiter.resume(throwing: CancellationError())
                    return
                }
                if flights[url] != nil {
                    flights[url]?.waiters[id] = waiter
                } else {
                    flights[url] = Flight(waiters: [id: waiter])
                    pending.append(url)
                    pump()
                }
            }
        } onCancel: {
            Task { await self.cancel(url, id: id) }
        }
        try Task.checkCancellation()
        return data
    }

    private func cancel(_ url: URL, id: UUID) {
        guard let waiter = flights[url]?.waiters.removeValue(forKey: id) else { return }
        waiter.resume(throwing: CancellationError())
        guard flights[url]?.waiters.isEmpty == true else { return }
        if let task = flights.removeValue(forKey: url)?.task {
            // Keep the slot reserved until transport actually exits, even
            // when the URL is requested again before cancellation returns.
            task.cancel()
        } else {
            pending.removeAll { $0 == url }
            pump()
        }
    }

    /// FIFO among currently admissible requests. At most one sleeper is
    /// needed, irrespective of how many tiles MapKit has asked for.
    private func pump() {
        while active < Self.maximumDownloads && !pending.isEmpty {
            let now = ContinuousClock.now
            guard let index = pending.firstIndex(where: { (pacing.deadline(for: $0) ?? now) <= now }) else {
                schedule(pending.compactMap { pacing.deadline(for: $0) }.min())
                return
            }
            let url = pending.remove(at: index)
            guard let id = flights[url]?.id else { continue }
            active += 1
            pacing.reserve(url, at: now)
            flights[url]?.task = Task {
                let result: Result<Data, Error>
                do { result = .success(try await download(url)) }
                catch { result = .failure(error) }
                finish(url, id: id, result: result)
            }
        }
        schedule(nil) // A slot completion will restart the pump if needed.
    }

    private func schedule(_ next: ContinuousClock.Instant?) {
        guard deadline != next else { return }
        wake?.cancel()
        deadline = next
        guard let next else {
            wake = nil
            return
        }
        wake = Task { [weak self] in
            do { try await Task.sleep(until: next, clock: .continuous) }
            catch { return }
            await self?.resumeQueue(at: next)
        }
    }

    private func resumeQueue(at time: ContinuousClock.Instant) {
        guard !Task.isCancelled, deadline == time else { return }
        deadline = nil
        wake = nil
        pump()
    }

    private func finish(_ url: URL, id: UUID, result: Result<Data, Error>) {
        active -= 1
        defer { pump() }
        guard flights[url]?.id == id, let flight = flights.removeValue(forKey: url) else { return }
        if case .success(let data) = result {
            cache.setObject(data as NSData, forKey: url as NSURL, cost: data.count)
        }
        for waiter in flight.waiters.values { waiter.resume(with: result) }
    }

    private func download(_ url: URL) async throws -> Data {
        try Task.checkCancellation()
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        let (data, response) = try await transport(request)
        guard let http = response as? HTTPURLResponse else { throw WeatherProviderError.invalidResponse }
        if http.statusCode == 429 || http.statusCode == 503 {
            let retry = Self.retryDelay(http.value(forHTTPHeaderField: "Retry-After"), at: Date())
            pacing.backOff(url, seconds: retry, at: .now)
        }
        try Task.checkCancellation()
        guard (200..<300).contains(http.statusCode), Self.isTilePNG(data) else {
            throw WeatherProviderError.invalidResponse
        }
        return data
    }

    /// Check bounds and PNG structure before retaining a tile. Decoding
    /// remains MapKit's job. A truncated image must never poison a retry.
    static func isTilePNG(_ data: Data) -> Bool {
        guard (57...2 * 1_024 * 1_024).contains(data.count),
              data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) else { return false }
        return data.withUnsafeBytes { bytes in
            func word(_ offset: Int) -> UInt32 {
                UInt32(bigEndian: bytes.loadUnaligned(fromByteOffset: offset, as: UInt32.self))
            }
            // Both XYZ and WMS MapKit tiles are square. A provider may also
            // serve a valid rectangular PNG, such as a legend or error panel.
            let width = word(16), height = word(20)
            guard word(8) == 13, word(12) == 0x49484452, // IHDR
                  (1...1024).contains(width), height == width else { return false }
            var offset = 33
            var hasPixels = false
            while offset <= bytes.count - 12 {
                let length = Int(word(offset))
                guard length <= bytes.count - offset - 12 else { return false }
                switch word(offset + 4) {
                case 0x49444154: hasPixels = hasPixels || length > 0 // IDAT
                case 0x49454e44: return hasPixels && length == 0 && offset + 12 == bytes.count // IEND
                default: break
                }
                offset += length + 12
            }
            return false
        }
    }

    static func retryDelay(_ value: String?, at now: Date) -> TimeInterval {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines) else { return 60 }
        if let seconds = Double(value), seconds.isFinite, seconds >= 0 { return max(1, seconds) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .gmt
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter.date(from: value).map { max(1, $0.timeIntervalSince(now)) } ?? 60
    }
}
