import Foundation

@MainActor
protocol CurrentLocationProviding {
    var canReuseCurrentLocation: Bool { get }
    func currentLocation() async throws -> SavedLocation
}

extension CurrentLocationProviding {
    var canReuseCurrentLocation: Bool { true }
}

extension SavedLocation {
    // Round only a device fix. A manually chosen city keeps its published
    // coordinates, including the precision needed to match an existing pin.
    static func roundedDeviceCoordinate(_ degrees: Double) -> Double {
        let rounded = (degrees * 100).rounded() / 100
        return rounded == 0 ? 0 : rounded
    }

    var approximateDeviceLocation: SavedLocation {
        var place = self
        place.id = Self.currentID
        place.latitude = Self.roundedDeviceCoordinate(latitude)
        place.longitude = Self.roundedDeviceCoordinate(longitude)
        place.isFavorite = false
        return place
    }
}

enum LocationServiceError: LocalizedError {
    case authorizationDenied
    case unavailable

    var errorDescription: String? {
        switch self {
        case .authorizationDenied: return String(localized: "Location access was not granted.")
        case .unavailable: return String(localized: "Live weather is temporarily unavailable")
        }
    }
}

#if os(tvOS)
@preconcurrency import CoreLocation
import MapKit

/// One CLLocationManager per lookup. Delegate messages from a cancelled
/// lookup cannot resolve the continuation of a newer request.
@MainActor
final class LocationService: NSObject, CurrentLocationProviding, CLLocationManagerDelegate {
    private var manager: CLLocationManager?
    private var continuation: CheckedContinuation<CLLocation, Error>?
    private var timeout: Task<Void, Never>?
    private var requestedFix = false

    var canReuseCurrentLocation: Bool {
        let status = CLLocationManager().authorizationStatus
        return status == .authorizedAlways || status == .authorizedWhenInUse
    }

    func currentLocation() async throws -> SavedLocation {
        try Task.checkCancellation()
        let manager = CLLocationManager()
        let id = ObjectIdentifier(manager)
        let fix = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (result: CheckedContinuation<CLLocation, Error>) in
                guard !Task.isCancelled else {
                    result.resume(throwing: CancellationError())
                    return
                }
                finish(.failure(CancellationError()))
                self.manager = manager
                self.continuation = result
                manager.desiredAccuracy = kCLLocationAccuracyKilometer
                manager.delegate = self
                if manager.authorizationStatus == .notDetermined {
                    manager.requestWhenInUseAuthorization()
                } else {
                    handleAuthorizationChange(manager.authorizationStatus)
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard let self, self.matches(id) else { return }
                self.finish(.failure(CancellationError()))
            }
        }
        try Task.checkCancellation()
        guard manager.authorizationStatus == .authorizedAlways || manager.authorizationStatus == .authorizedWhenInUse else {
            throw LocationServiceError.authorizationDenied
        }
        let item = await LocalityLookup(location: fix)?.firstItem()
        try Task.checkCancellation()

        let address = item?.addressRepresentations
        // A map item's name can be a street address or a private POI.
        // Show at most the city and region on a shared television.
        return SavedLocation(
            id: SavedLocation.currentID,
            name: address?.cityName ?? String(localized: "Current Location"),
            administrativeArea: "",
            country: address?.regionName ?? address?.region?.identifier ?? "",
            countryCode: address?.region?.identifier,
            latitude: fix.coordinate.latitude,
            longitude: fix.coordinate.longitude,
            timezoneIdentifier: item?.timeZone?.identifier ?? TimeZone.current.identifier,
            isFavorite: false
        )
    }

    private func matches(_ id: ObjectIdentifier) -> Bool {
        manager.map(ObjectIdentifier.init) == id
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let id = ObjectIdentifier(manager)
        let coordinate = locations.last(where: { $0.horizontalAccuracy >= 0 })?.coordinate
        Task { @MainActor [weak self] in
            guard let self, self.matches(id) else { return }
            guard let coordinate, CLLocationCoordinate2DIsValid(coordinate) else {
                self.finish(.failure(LocationServiceError.unavailable))
                return
            }
            // desiredAccuracy is a request to the system, not a precision
            // guarantee. Discard extra digits before even asking MapKit.
            self.finish(.success(CLLocation(
                latitude: SavedLocation.roundedDeviceCoordinate(coordinate.latitude),
                longitude: SavedLocation.roundedDeviceCoordinate(coordinate.longitude)
            )))
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        let id = ObjectIdentifier(manager)
        Task { @MainActor [weak self] in
            guard let self, self.matches(id) else { return }
            self.finish(.failure(LocationServiceError.unavailable))
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let id = ObjectIdentifier(manager)
        Task { @MainActor [weak self] in
            guard let self, self.matches(id), let status = self.manager?.authorizationStatus else { return }
            self.handleAuthorizationChange(status)
        }
    }

    private func handleAuthorizationChange(_ status: CLAuthorizationStatus) {
        guard let manager, continuation != nil else { return }
        switch status {
        case .authorizedAlways, .authorizedWhenInUse:
            guard !requestedFix else { return }
            requestedFix = true
            manager.requestLocation()
            timeout = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(15)) } catch { return }
                guard !Task.isCancelled else { return }
                self?.finish(.failure(LocationServiceError.unavailable))
            }
        case .denied, .restricted:
            finish(.failure(LocationServiceError.authorizationDenied))
        case .notDetermined: break
        @unknown default: finish(.failure(LocationServiceError.unavailable))
        }
    }

    private func finish(_ result: Result<CLLocation, Error>) {
        guard let continuation else { return }
        self.continuation = nil
        timeout?.cancel()
        timeout = nil
        manager?.delegate = nil
        if requestedFix { manager?.stopUpdatingLocation() }
        manager = nil
        requestedFix = false
        continuation.resume(with: result)
    }
}

/// Naming the city is optional. A stalled geocoder must not block a usable
/// location fix, and switching cities must release this request immediately.
@MainActor
private final class LocalityLookup {
    private let request: MKReverseGeocodingRequest
    private var continuation: CheckedContinuation<Void, Never>?
    private var item: MKMapItem?
    private var timeout: Task<Void, Never>?

    init?(location: CLLocation) {
        guard let request = MKReverseGeocodingRequest(location: location) else { return nil }
        self.request = request
    }

    func firstItem() async -> MKMapItem? {
        await withTaskCancellationHandler {
            await withCheckedContinuation { (result: CheckedContinuation<Void, Never>) in
                guard !Task.isCancelled else {
                    result.resume()
                    return
                }
                continuation = result
                timeout = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(5)) } catch { return }
                    self?.cancel()
                }
                request.getMapItems { [weak self] items, _ in self?.finish(items?.first) }
            }
        } onCancel: {
            Task { @MainActor in self.cancel() }
        }
        return item
    }

    private func cancel() {
        guard continuation != nil else { return }
        finish(nil)
        request.cancel()
    }

    private func finish(_ item: MKMapItem?) {
        guard let continuation else { return }
        self.continuation = nil
        timeout?.cancel()
        timeout = nil
        self.item = item
        continuation.resume()
    }
}
#else
@MainActor
struct LocationService: CurrentLocationProviding {
    func currentLocation() async throws -> SavedLocation { throw LocationServiceError.authorizationDenied }
}
#endif
