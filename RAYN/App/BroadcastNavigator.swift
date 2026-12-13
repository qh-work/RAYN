import Foundation
import Observation

/// The clock is monotonic. A remote step extends the existing deadline
/// without publishing a view update or creating a task for every focus move.
@Observable @MainActor
final class BroadcastNavigator {
    enum Overlay: Hashable { case settings, cities, dailyDetail, astronomyDetail, conditions, alerts }
    typealias Instant = ContinuousClock.Instant

    private(set) var scene: BroadcastScene
    private(set) var visibleScenes: [BroadcastScene]
    private(set) var isPaused = false
    private(set) var controlsVisible = true
    var home: BroadcastScene { visibleScenes.contains(.current) ? .current : (visibleScenes.first ?? .current) }

    @ObservationIgnored var onChange: ((BroadcastScene) -> Void)?
    @ObservationIgnored private var isActive = false
    @ObservationIgnored private var overlays: Set<Overlay> = []
    @ObservationIgnored private var rotationInterval: Duration?
    @ObservationIgnored private var nextRotation: Instant?
    @ObservationIgnored private var hideControls: Instant?
    @ObservationIgnored private var wakeAt: Instant?
    @ObservationIgnored private var timer: Task<Void, Never>?
    private let now: () -> Instant
    private let keepControlsVisible: Bool

    init(settings: AppSettings, initial: BroadcastScene? = nil, keepControlsVisible: Bool = false,
         now: @escaping () -> Instant = { .now }) {
        let visible = settings.visibleScenes
        self.visibleScenes = visible
        self.now = now
        self.keepControlsVisible = keepControlsVisible
        let first: BroadcastScene = visible.contains(.current) ? .current : (visible.first ?? .current)
        self.scene = initial.flatMap { visible.contains($0) || $0 == .airQuality ? $0 : nil } ?? first
        configure(settings)
    }

    deinit { timer?.cancel() }

    func configure(_ settings: AppSettings) {
        let visible = settings.visibleScenes
        if visibleScenes != visible { visibleScenes = visible }
        rotationInterval = settings.automaticRotation && visible.count > 1
            ? .seconds(max(8, min(30, settings.rotationSeconds))) : nil
        if !settings.automaticRotation && isPaused { isPaused = false }
        if scene != .airQuality && !visible.contains(scene) { change(to: home) }
        interact()
    }

    func setActive(_ active: Bool) {
        guard isActive != active else { return }
        isActive = active
        interact()
    }

    func setOverlay(_ overlay: Overlay, presented: Bool) {
        if presented { overlays.insert(overlay) } else { overlays.remove(overlay) }
        interact()
    }

    func select(_ next: BroadcastScene) {
        guard next == .airQuality || visibleScenes.contains(next) else { return }
        change(to: next)
        interact()
    }

    func step(by direction: Int) {
        select(neighbor(direction))
    }

    func togglePause() {
        isPaused.toggle()
        interact()
    }

    func interact() {
        let date = now()
        if !controlsVisible { controlsVisible = true }
        let running = isActive && overlays.isEmpty
        hideControls = running && !keepControlsVisible ? date.advanced(by: .seconds(5)) : nil
        // Air quality is a detail. Give the home screen a full interval
        // once the user returns, just as when dismissing a sheet.
        nextRotation = running && !isPaused && scene != .airQuality
            ? rotationInterval.map { date.advanced(by: $0) } : nil
        scheduleWake()
    }

    private func change(to next: BroadcastScene) {
        guard scene != next else { return }
        scene = next
        onChange?(next)
    }

    private func neighbor(_ direction: Int) -> BroadcastScene {
        let index = visibleScenes.firstIndex(of: scene) ?? visibleScenes.firstIndex(of: home) ?? 0
        let count = visibleScenes.count
        return visibleScenes[(index + direction % count + count) % count]
    }

    // Always recheck both deadlines after waking. Focus, pause, a modal
    // presentation or suspension may have invalidated the original wake.
    func processDeadlines() {
        let date = now()
        if let deadline = hideControls, date >= deadline {
            controlsVisible = false
            hideControls = nil
        }
        if let deadline = nextRotation, date >= deadline {
            nextRotation = rotationInterval.map { date.advanced(by: $0) }
            change(to: neighbor(1))
        }
        scheduleWake()
    }

    private func scheduleWake() {
        let next = [hideControls, nextRotation].compactMap { $0 }.min()
        if let wakeAt, let next, wakeAt <= next { return }
        timer?.cancel()
        timer = nil
        wakeAt = next
        guard let next else { return }
        timer = Task { [weak self] in
            do { try await Task.sleep(until: next, clock: .continuous) } catch { return }
            guard !Task.isCancelled, let self else { return }
            self.wakeAt = nil
            self.timer = nil
            self.processDeadlines()
        }
    }
}
