import MapKit
import SwiftUI

struct RadarTileMapView: UIViewRepresentable {
    let location: SavedLocation
    let frameID: Int
    let tileURLTemplate: String
    let maximumZoom: Int
    let tilePixels: Int
    let onMapReady: () -> Void
    let onFramePresented: (_ id: Int, _ loadingMore: Bool) -> Bool
    let onFrameSettled: (_ id: Int) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MapSurface {
        let surface = MapSurface(frame: .zero)
        let mapView = surface.map
        mapView.delegate = context.coordinator
        let configuration = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        configuration.pointOfInterestFilter = MKPointOfInterestFilter(including: [])
        configuration.showsTraffic = false
        mapView.preferredConfiguration = configuration
        mapView.isScrollEnabled = false
        mapView.isZoomEnabled = false
        mapView.showsScale = false
        surface.addSubview(mapView)
        return surface
    }

    func updateUIView(_ surface: MapSurface, context: Context) {
        if surface.map.bounds.isEmpty {
            surface.onLayout = { [weak coordinator = context.coordinator] map in
                coordinator?.update(self, on: map)
            }
            return
        }
        surface.onLayout = nil
        context.coordinator.update(self, on: surface.map)
    }

    static func dismantleUIView(_ surface: MapSurface, coordinator: Coordinator) {
        surface.map.delegate = nil
        surface.onLayout = nil
        coordinator.prepareForRemoval(from: surface.map)
    }

    /// Wait for the real layout instead of requesting world tiles on a
    /// zero-sized viewport. MapKit keeps full control of its own subviews.
    final class MapSurface: UIView {
        let map = MKMapView(frame: .zero)
        var onLayout: ((MKMapView) -> Void)?

        override func layoutSubviews() {
            super.layoutSubviews()
            map.frame = bounds
            guard !bounds.isEmpty, let action = onLayout else { return }
            onLayout = nil
            action(map)
        }
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        private var current: RadarTileMapView?
        private var displayed: RadarTileOverlay?
        private var pending: RadarTileOverlay?
        private var annotation: MKPointAnnotation?
        private var didReportMapReady = false

        func update(_ view: RadarTileMapView, on mapView: MKMapView) {
            if current?.location != view.location {
                prepareForRemoval(from: mapView)
                place(view.location, on: mapView)
            }
            current = view
            if pending?.matches(view) == true { return }

            // Keep the drawn image visible while waiting for its successor.
            // Scrubbing back to it requires neither a new overlay nor a fetch.
            if let superseded = pending {
                pending = nil
                superseded.cancelPendingRequests()
                mapView.removeOverlay(superseded)
            }
            guard displayed?.matches(view) != true else { return }

            let next = RadarTileOverlay(view)
            pending = next
            next.onFirstTileLoaded = { [weak self, weak next] in
                guard let self, let next, next === self.pending, !self.didReportMapReady else { return }
                self.didReportMapReady = true
                self.current?.onMapReady()
            }
            next.onFirstDraw = { [weak self, weak next, weak mapView] more in
                guard let self, let next, let mapView, let current = self.current,
                      next === self.pending, next.matches(current) else { return }
                // The remote may have moved again before SwiftUI delivers
                // its next update. Ask the player before replacing an image.
                guard current.onFramePresented(current.frameID, more) else {
                    self.pending = nil
                    next.cancelPendingRequests()
                    mapView.removeOverlay(next)
                    return
                }
                if let old = self.displayed {
                    old.cancelPendingRequests()
                    mapView.removeOverlay(old)
                }
                self.displayed = next
                self.pending = nil
            }
            next.onSettled = { [weak self, weak next] in
                guard let self, let next, let current = self.current,
                      next === self.displayed, next.matches(current) else { return }
                current.onFrameSettled(current.frameID)
            }
            mapView.addOverlay(next, level: .aboveRoads)
        }

        func prepareForRemoval(from mapView: MKMapView) {
            current = nil
            didReportMapReady = false
            for overlay in [pending, displayed].compactMap({ $0 }) {
                overlay.cancelPendingRequests()
                mapView.removeOverlay(overlay)
            }
            pending = nil
            displayed = nil
            if let annotation { mapView.removeAnnotation(annotation) }
            annotation = nil
        }

        private func place(_ location: SavedLocation, on mapView: MKMapView) {
            let coordinate = CLLocationCoordinate2D(latitude: location.latitude, longitude: location.longitude)
            // Use a fixed projected span, so even cities near the equator
            // stay within RainViewer's supported zoom on a 1920-point TV.
            let center = MKMapPoint(coordinate)
            let width = MKMapRect.world.size.width * 14.5 / 360
            let height = width * 0.52
            let rect = MKMapRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height)
            mapView.setVisibleMapRect(rect, animated: false)
            let pin = MKPointAnnotation()
            pin.coordinate = coordinate
            pin.title = location.name
            annotation = pin
            mapView.addAnnotation(pin)
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let layer = overlay as? RadarTileOverlay { return RadarTileRenderer(tileOverlay: layer) }
            return MKOverlayRenderer(overlay: overlay)
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            let identifier = "RAYNLocationPin"
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: identifier) as? MKMarkerAnnotationView
                ?? MKMarkerAnnotationView(annotation: annotation, reuseIdentifier: identifier)
            view.annotation = annotation
            view.displayPriority = .required
            view.markerTintColor = .white
            view.glyphTintColor = UIColor(red: 0.08, green: 0.15, blue: 0.22, alpha: 1)
            view.glyphImage = UIImage(systemName: "circle.fill")
            return view
        }
    }
}

/// Drawing callbacks also occur on tile-only updates, unlike base-map completion.
private final class RadarTileRenderer: MKTileOverlayRenderer {
    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        super.draw(mapRect, zoomScale: zoomScale, in: context)
        (overlay as? RadarTileOverlay)?.reportFirstDraw(in: mapRect)
    }
}

/// MapKit may draw from multiple threads. Tile completion, draw receipts
/// and teardown all share this lock. No call into MapKit holds the lock.
/// Configure inherited properties before adding the overlay. Worker tasks
/// access only immutable metadata and state protected by taskLock. The
/// callback properties are read and written exclusively on the main actor.
private final class RadarTileOverlay: MKTileOverlay, @unchecked Sendable {
    private let frameID: Int
    private let template: String
    private let taskLock = NSLock()
    private var pendingTasks: [UUID: Task<Void, Never>] = [:]
    private var cancelled = false
    private var loadedRects: [MKMapRect] = []
    private var didReportDraw = false
    private var awaitingSettle = false
    @MainActor var onFirstTileLoaded: (@MainActor () -> Void)?
    @MainActor var onFirstDraw: (@MainActor (Bool) -> Void)?
    @MainActor var onSettled: (@MainActor () -> Void)?

    @MainActor init(_ view: RadarTileMapView) {
        frameID = view.frameID
        template = view.tileURLTemplate
        super.init(urlTemplate: view.tileURLTemplate)
        let edge = CGFloat(view.tilePixels)
        tileSize = CGSize(width: edge, height: edge)
        minimumZ = 1
        maximumZ = min(max(view.maximumZoom, 1), 20)
        canReplaceMapContent = false
    }

    @MainActor func matches(_ view: RadarTileMapView) -> Bool {
        frameID == view.frameID && template == view.tileURLTemplate
            && tileSize.width == CGFloat(view.tilePixels) && maximumZ == min(max(view.maximumZoom, 1), 20)
    }

    override func loadTile(at path: MKTileOverlayPath, result: @escaping @Sendable (Data?, Error?) -> Void) {
        guard let url = RadarTileURL.resolve(template, z: path.z, x: path.x, y: path.y,
                                             scale: path.contentScaleFactor > 1 ? 2 : 1) else {
            result(nil, WeatherProviderError.invalidURL)
            return
        }
        let span = MKMapRect.world.size.width / Double(1 << path.z)
        let tile = MKMapRect(x: Double(path.x) * span, y: Double(path.y) * span, width: span, height: span)
        let id = UUID()
        // A cache hit may complete on another executor immediately.
        taskLock.lock()
        guard !cancelled else {
            taskLock.unlock()
            result(nil, CancellationError())
            return
        }
        pendingTasks[id] = Task { [weak self] in
            defer { self?.removeTask(id) }
            do {
                let data = try await RadarTileStore.shared.data(for: url)
                try Task.checkCancellation()
                guard self?.didLoad(tile) == true else { throw CancellationError() }
                result(data, nil)
            } catch {
                result(nil, error)
            }
        }
        taskLock.unlock()
    }

    func cancelPendingRequests() {
        taskLock.lock()
        cancelled = true
        let tasks = Array(pendingTasks.values)
        pendingTasks.removeAll()
        loadedRects.removeAll()
        taskLock.unlock()
        tasks.forEach { $0.cancel() }
    }

    private func removeTask(_ id: UUID) {
        taskLock.lock()
        defer { taskLock.unlock() }
        pendingTasks[id] = nil
        guard !cancelled, awaitingSettle, pendingTasks.isEmpty else { return }
        awaitingSettle = false
        DispatchQueue.main.async { [weak self] in self?.onSettled?() }
    }

    private func didLoad(_ rect: MKMapRect) -> Bool {
        taskLock.lock()
        defer { taskLock.unlock() }
        guard !cancelled else { return false }
        if !didReportDraw {
            if loadedRects.isEmpty {
                DispatchQueue.main.async { [weak self] in self?.onFirstTileLoaded?() }
            }
            loadedRects.append(rect)
        }
        return true
    }

    func reportFirstDraw(in rect: MKMapRect) {
        taskLock.lock()
        defer { taskLock.unlock() }
        // Ignore the empty draws MapKit issues before a tile arrives, as
        // well as unrelated redraws elsewhere on the map.
        guard !cancelled, !didReportDraw, loadedRects.contains(where: { $0.intersects(rect) }) else { return }
        didReportDraw = true
        loadedRects.removeAll()
        let more = !pendingTasks.isEmpty
        awaitingSettle = more
        DispatchQueue.main.async { [weak self] in self?.onFirstDraw?(more) }
    }

    deinit { cancelPendingRequests() }
}
