import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

extension CoreChecks {
    static func checkRadarProviders(at now: Date) async throws {
        try checkWMS(at: now)
        let history = try checkRainViewer(at: now)
        try checkPlaybackRefresh(history)
        try checkPlaybackSelection()
        try await checkRadarPacing()
    }

    private static func checkWMS(at now: Date) throws {
        func capabilities(_ layers: String) -> Data {
            Data("""
            <WMS_Capabilities xmlns="http://www.opengis.net/wms"><Capability><Layer>
            \(layers)
            </Layer></Capability></WMS_Capabilities>
            """.utf8)
        }
        let last = now.ISO8601Format()
        let first = now.addingTimeInterval(-7200).ISO8601Format()
        let revised = String(first.dropLast()) + ".500Z"
        let selected = try NOAARadarProvider.parseCapabilities(capabilities("""
            <CRS>EPSG:3857</CRS>
            <Dimension name="time"><![CDATA[\(first),\(revised),\(last)]]></Dimension>
            <Layer><Name>other</Name><Dimension name="time">\(first)</Dimension></Layer>
            <Layer><Name>conus_bref_qcd</Name><Style><Name>other</Name></Style></Layer>
            """), at: now)
        try expect(selected.frames.count == 2 && selected.frames.last?.date == now,
                   "WMS inherits only the selected layer's parent dimensions")
        let template = selected.frames[0].tileURLTemplate!
        let url = RadarTileURL.resolve(template, z: 4, x: 2, y: 3)!
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
        try expect(items.first { $0.name == "time" }?.value == revised &&
                   items.first { $0.name == "layers" }?.value == "conus_bref_qcd",
                   "WMS keeps the advertised subsecond revision and product")
        try expect(items.first { $0.name == "width" }?.value == "512" &&
                   items.first { $0.name == "height" }?.value == "512" &&
                   selected.frames[0].tileDescriptor?.tilePixels == 512,
                   "WMS supplies 512-pixel tiles for the 2× Apple TV map")
        let sibling = capabilities("""
            <Layer><Name>other</Name><CRS>EPSG:3857</CRS>
            <Dimension name="time">\(last)</Dimension></Layer>
            <Layer><Name>conus_bref_qcd</Name></Layer>
            """)
        try expect((try? NOAARadarProvider.parseCapabilities(sibling, at: now)) == nil,
                   "WMS rejects a product relying on a sibling's CRS and time")
        let dense = try NOAARadarProvider.advertisedTimes("\(first)/\(last)/PT1S", at: now)
        try expect(dense.count == 13 && dense.first == now.addingTimeInterval(-7200) && dense.last == now,
                   "dense WMS sampling spans the full window")
        let uneven = try NOAARadarProvider.advertisedTimes("\(first)/\(last)/PT9M", at: now)
        let indices = uneven.map { Int($0.timeIntervalSince(now) + 7200) / 540 }
        try expect(indices == [0, 1, 2, 3, 4, 5, 7, 8, 9, 10, 11, 12, 13],
                   "WMS rounds halfway to the later frame without inventing the interval's end")
        try expect((try? NOAARadarProvider.advertisedTimes("\(first)/\(last)/PT1M2M", at: now)) == nil,
                   "WMS rejects repeated interval components")
        try expect(RadarTileURL.resolve("https://example.org/{z}/{x}/{key}", z: 5, x: 2, y: 1) == nil,
                   "unresolved template cannot become a tile")
    }

    private static func checkRainViewer(at now: Date) throws -> RadarSnapshot {
        let time = Int(now.timeIntervalSince1970)
        func feed(_ host: String) -> Data {
            Data("""
            {"host":"\(host)","generated":\(time - 1),"radar":{
             "past":[{"time":\(time - 60),"path":"/v2/radar/new"},
                     {"time":\(time - 7201),"path":"/v2/radar/tooOld"},
                     {"time":\(time - 7200),"path":"/v2/radar/old"},
                     {"time":\(time - 1800),"path":"/v2/radar/middle"},
                     {"time":\(time - 60),"path":"/v2/radar/revised_2-3"},
                     {"time":\(time - 10),"path":"/v2/radar/a%2fb"},
                     {"time":\(time - 2),"path":"/v2/radar/../invalid"},
                     {"time":\(time),"path":"/v2/radar/afterGeneration"},
                     {"time":\(time + 1),"path":"/v2/radar/future"}],
             "nowcast":[{"time":\(time - 90),"path":"/v2/radar/extrapolated"}]}}
            """.utf8)
        }
        let history = try RainViewerRadarProvider.parse(feed("https://tilecache.rainviewer.com/"), at: now)
        try expect(history.frames.map(\.timestamp) == [time - 7200, time - 1800, time - 60] &&
                   history.selectedIndex == 2, "RainViewer sorts unique valid observations, excluding nowcast")
        let descriptor = history.frames[2].tileDescriptor!
        let tile = RadarTileURL.resolve(descriptor.urlTemplate, z: 7, x: 37, y: 49)!
        try expect(tile.absoluteString == "https://tilecache.rainviewer.com/v2/radar/revised_2-3/512/7/37/49/2/1_0.png"
                   && descriptor.palette == .universalBlue && descriptor.maximumZoom == 7 && descriptor.tilePixels == 512,
                   "RainViewer uses the issued path and supported palette and zoom")
        let bad = ["https://rainviewer.com.test", "https://.rainviewer.com", "http://tile.rainviewer.com",
                   "https://user@rainviewer.com", "https://rainviewer.com:444", "https://rainviewer.com/x",
                   "https://rainviewer.com?url=other"]
        try expect(bad.allSatisfy { (try? RainViewerRadarProvider.parse(feed($0), at: now)) == nil },
                   "RainViewer accepts only unambiguous HTTPS service origins")
        let empty = Data(#"{"host":"https://tile.rainviewer.com","radar":{"past":[]}}"#.utf8)
        let absent = try RainViewerRadarProvider.parse(empty, at: now)
        try expect(!absent.isAvailable && absent.frames.isEmpty, "an empty feed cannot manufacture radar frames")
        return history
    }

    private static func checkPlaybackRefresh(_ history: RadarSnapshot) throws {
        var playback = RadarPlayback()
        playback.replace(with: history, autoplay: true)
        let stale = playback.request!
        playback.step(-1)
        playback.step(1)
        let latest = playback.request!
        try expect(!playback.presented(stale) && playback.presented(latest, loadingMore: true),
                   "scrubbing away and back rejects a late receipt for the same timestamp")
        playback.toggle()
        playback.settled(stale)
        try expect(playback.displayedFrame == latest.frame && playback.readyToAdvance == nil,
                   "the clock follows the first draw while remaining tiles hold autoplay")
        playback.settled(latest)
        try expect(playback.readyToAdvance == latest, "the current layer settling releases autoplay")
        try expect(playback.timeFraction(history.frames[1]) > 0.75 && playback.timeFraction(latest.frame) == 1,
                   "timeline spacing tracks actual time between observations")
        playback.pause()
        var refresh = history
        refresh.frames.removeFirst()
        refresh.selectedIndex = 1
        playback.replace(with: refresh, autoplay: true)
        try expect(playback.displayedIndex == 1 && playback.generation == latest.generation &&
                   !playback.isPlaying && playback.pending == nil,
                   "a refreshed timeline preserves the paused image and mounted map")
        refresh.frames[1].tileURLTemplate = "https://example.org/revised"
        playback.replace(with: refresh, autoplay: true)
        try expect(playback.displayedFrame == nil && playback.generation != latest.generation,
                   "a corrected image for the same timestamp requires another draw")
        playback.step(.min)
        playback.step(.max)
        try expect(playback.requestedIndex == 1, "remote stepping clamps at both ends without arithmetic overflow")
    }

    private static func checkPlaybackSelection() throws {
        func timeline(_ times: [Int]) -> RadarSnapshot {
            RadarSnapshot(frames: times.map { RadarFrame(timestamp: $0, source: "WMS") },
                          selectedIndex: times.count - 1, isAvailable: true, message: nil)
        }
        var live = RadarPlayback()
        let first = timeline([0, 600, 1200])
        live.replace(with: first, autoplay: false)
        let drawn = live.request!
        try expect(live.presented(drawn), "initial reduced-motion observation is visible")
        live.replace(with: timeline([600, 1200, 1800]), autoplay: false)
        try expect(!live.isPlaying && live.displayedFrame == drawn.frame &&
                   live.pending?.frame.timestamp == 1800 && live.generation == drawn.generation,
                   "an untouched timeline follows the latest while keeping the previous image until draw")

        var paused = RadarPlayback()
        paused.replace(with: first, autoplay: true)
        paused.toggle()
        paused.replace(with: timeline([600, 1200, 1800]), autoplay: true)
        try expect(!paused.isPlaying && paused.request?.frame.timestamp == 1200,
                   "explicitly pausing on the last frame pins that observation")
        paused.step(-1)
        let interrupted = paused.request!
        paused.replace(with: timeline([390, 750, 1400]), autoplay: true)
        try expect(!paused.presented(interrupted) && paused.pending?.frame.timestamp == 750,
                   "a seek interrupted by WMS resampling moves to the nearest observation")
        try expect(paused.presented(paused.pending!), "nearest observation acknowledges the revised request")
        paused.replace(with: timeline([540, 790, 1800]), autoplay: true)
        try expect(paused.pending?.frame.timestamp == 540,
                   "successive resamplings stay anchored to the selection and never drift")
        paused.replace(with: .unavailable, autoplay: true)
        paused.replace(with: timeline([900]), autoplay: true)
        paused.replace(with: timeline([1000, 1900, 2500]), autoplay: true)
        try expect(!paused.isPlaying && paused.requestedIndex == 0,
                   "an expired selection clamps to the oldest frame and stays paused across outages")
    }

    private static func checkRadarPacing() async throws {
        let tiles = URL(string: "https://tilecache.rainviewer.com/tile.png")!
        let peer = URL(string: "https://tile.rainviewer.com/other.png")!
        let independent = URL(string: "https://tiles.example.org/other.png")!
        var pacing = RadarRequestPacing()
        let now = ContinuousClock.now
        pacing.reserve(tiles, at: now)
        try expect(pacing.deadline(for: peer)! > now.advanced(by: .milliseconds(666)) &&
                   pacing.deadline(for: independent) == nil, "RainViewer tile origins share a sub-90/minute budget")
        pacing.backOff(tiles, seconds: 120, at: now)
        pacing.backOff(peer, seconds: 5, at: now.advanced(by: .seconds(2)))
        try expect(pacing.deadline(for: peer) == now.advanced(by: .seconds(120)),
                   "a later short Retry-After cannot truncate an earlier backoff")
        let png = DelayedTile.png
        try expect(RadarTileStore.isTilePNG(png) && !RadarTileStore.isTilePNG(png.dropLast()),
                   "truncated PNGs never enter the tile cache")
        // A complete, transparent 2 × 1 PNG with valid checksums.
        let rectangle = Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAIAAAABCAQAAABeK7cBAAAAC0lEQVR42mNgAAIAAAUAAen63NgAAAAASUVORK5CYII=")!
        try expect(!RadarTileStore.isTilePNG(rectangle), "rectangular PNGs cannot be mistaken for MapKit tiles")

        let shared = DelayedTile()
        let sharedStore = RadarTileStore(transport: { await shared.fetch($0) })
        let survivor = Task { try await sharedStore.data(for: independent) }
        try await eventually("waiting for a shared tile transport") { await shared.requests == 1 }
        var detached = false
        let withdrawing = Task {
            do { _ = try await sharedStore.data(for: independent) }
            catch is CancellationError { detached = true }
            catch { }
        }
        await Task.yield()
        withdrawing.cancel()
        try await eventually("the withdrawn listener must not wait for a shared transport") { detached }
        await shared.release()
        let survivorData = try await survivor.value
        let sharedCount = await shared.requests
        try expect(survivorData == png && sharedCount == 1,
                   "one listener exits promptly while a blocked tile continues for the other")

        let delayed = DelayedTile()
        let store = RadarTileStore(transport: { await delayed.fetch($0) })
        var cancelled = false
        let task = Task {
            do { _ = try await store.data(for: independent) }
            catch is CancellationError { cancelled = true }
            catch { }
        }
        try await eventually("waiting for a suspended tile") { await delayed.requests == 1 }
        task.cancel()
        try await eventually("waiting for a cancelled consumer to leave a blocked transport") { cancelled }
        let replacement = try await store.data(for: independent)
        let count = await delayed.requests
        await delayed.release()
        try expect(replacement == png && count == 2, "a cancelled transport never blocks a new request for the same tile")
    }
}

private actor DelayedTile {
    static let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aD1sAAAAASUVORK5CYII=")!
    private(set) var requests = 0
    private var first: CheckedContinuation<Void, Never>?

    func fetch(_ request: URLRequest) async -> (Data, URLResponse) {
        requests += 1
        if requests == 1 { await withCheckedContinuation { first = $0 } }
        return (Self.png, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }

    func release() {
        first?.resume()
        first = nil
    }
}
