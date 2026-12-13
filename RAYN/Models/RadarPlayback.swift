import Foundation

/// A request belongs to one map and one remote action. Matching only an
/// index would allow A → B → A or a revised tile at the same time to
/// acknowledge the wrong draw. Only the last drawn frame labels the UI.
struct RadarPlayback: Equatable {
    struct Request: Equatable {
        let generation: Int
        let revision: Int
        let index: Int
        let frame: RadarFrame
    }

    private(set) var frames: [RadarFrame] = []
    private(set) var requestedIndex = 0
    private(set) var displayedIndex: Int?
    private(set) var failed = false
    private(set) var generation = 0
    private(set) var buffering: Request?
    private var revision = 0
    private var playbackEnabled: Bool?
    // An untouched timeline follows the provider's latest observation. Once
    // selected, keep the original instant across successive WMS resamplings.
    private var selectedTime: Date?

    var isPlaying: Bool { frames.count > 1 && playbackEnabled == true }
    var displayedFrame: RadarFrame? { displayedIndex.flatMap { frames[safe: $0] } }
    var request: Request? {
        guard let frame = frames[safe: requestedIndex] else { return nil }
        return Request(generation: generation, revision: revision, index: requestedIndex, frame: frame)
    }
    var pending: Request? {
        guard !failed, displayedIndex != requestedIndex else { return nil }
        return request
    }
    var readyToAdvance: Request? {
        guard isPlaying, frames.count > 1, !failed, buffering == nil, displayedIndex == requestedIndex else { return nil }
        return request
    }

    /// Nonuniform WMS time steps must not look like a uniform clock.
    func timeFraction(_ frame: RadarFrame) -> Double {
        guard let first = frames.first, let last = frames.last, last.timestamp > first.timestamp else { return 0.5 }
        let span = last.date.timeIntervalSince(first.date)
        return min(max(frame.date.timeIntervalSince(first.date) / span, 0), 1)
    }

    mutating func replace(with radar: RadarSnapshot, autoplay: Bool) {
        let previous = displayedFrame
        frames = radar.isAvailable ? radar.frames : []
        if playbackEnabled == nil, !frames.isEmpty { playbackEnabled = autoplay }
        let retained = previous.flatMap { frames.firstIndex(of: $0) }
        let nearest = selectedTime.flatMap { time in
            frames.indices.min {
                abs(frames[$0].date.timeIntervalSince(time)) < abs(frames[$1].date.timeIntervalSince(time))
            }
        }
        requestedIndex = nearest ?? min(max(0, radar.selectedIndex), max(0, frames.count - 1))
        if let retained, !failed {
            // A periodic timeline refresh frequently reindexes the very
            // same visible image. Do not remount MapKit or flash a cover.
            revision &+= 1
            displayedIndex = retained
            buffering = nil
        } else {
            restart()
        }
    }

    mutating func restart() {
        generation &+= 1
        displayedIndex = nil
        buffering = nil
        failed = false
    }

    @discardableResult
    mutating func presented(_ receipt: Request, loadingMore: Bool = false) -> Bool {
        guard pending == receipt else { return false }
        displayedIndex = receipt.index
        buffering = loadingMore ? receipt : nil
        return true
    }

    /// Visible tiles may take longer than the first draw, particularly
    /// under provider pacing. This hold never blocks manual controls.
    mutating func settled(_ receipt: Request) {
        if buffering == receipt { buffering = nil }
    }

    mutating func timeout(_ request: Request) {
        guard pending == request else { return }
        failed = true
        playbackEnabled = false
    }

    mutating func pause() {
        playbackEnabled = false
        if selectedTime == nil { selectedTime = request?.frame.date }
    }

    mutating func toggle() {
        guard !failed, frames.count > 1 else { return }
        if isPlaying { pause() } else { playbackEnabled = true }
    }

    mutating func step(_ delta: Int) {
        guard !failed, !frames.isEmpty, delta != 0 else { return }
        pause()
        let movement = min(frames.count - 1 - requestedIndex, max(-requestedIndex, delta))
        if movement != 0 { select(requestedIndex + movement) }
    }

    mutating func advance(after receipt: Request) {
        guard readyToAdvance == receipt else { return }
        select((receipt.index + 1) % frames.count)
    }

    private mutating func select(_ index: Int) {
        revision &+= 1
        requestedIndex = index
        selectedTime = frames[index].date
        buffering = nil
    }
}
