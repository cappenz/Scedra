import CoreLocation
import Foundation

/// When-In-Use GPS through `CLLocationManager`.
/// Simulator Features → Location reaches the app the same way a device GPS fix does.
/// Apple Park is a valid origin when that is the injected location — it is never special-cased away.
final class LocationProvider: NSObject, CLLocationManagerDelegate {
    /// Reject stale last-known values. Simulator injections are timestamped now.
    static let maxAgeSeconds: TimeInterval = 180
    /// Negative accuracy is invalid. Past a kilometer is not a usable driving origin.
    static let maxHorizontalAccuracy: CLLocationAccuracy = 1_000
    /// Search can reuse a pin from earlier today / this week when GPS is off.
    static let searchFixMaxAgeSeconds: TimeInterval = 7 * 24 * 60 * 60
    static let lastKnownLatitudeKey = "scedra.lastKnownLatitude"
    static let lastKnownLongitudeKey = "scedra.lastKnownLongitude"
    static let lastKnownTimestampKey = "scedra.lastKnownTimestamp"

    private let manager = CLLocationManager()
    private var authorizationWaiter: CheckedContinuation<CLAuthorizationStatus, Never>?
    private var locationWaiters: [CheckedContinuation<CLLocation?, Never>] = []
    private var timeoutTask: Task<Void, Never>?
    private var cached: (location: CLLocation, taken: Date)?

    override init() {
        super.init()
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        manager.distanceFilter = kCLDistanceFilterNone
        manager.delegate = self
    }

    /// Recent, authorized, accuracy-sane fix. Nil if denied, unset in Simulator, or garbage.
    func currentFix() async -> CLLocation? {
        if let cached, Self.isUsableFix(cached.location) {
            remember(cached.location)
            return cached.location
        }
        guard await ensureAuthorized() else { return nil }
        if let last = manager.location, Self.isUsableFix(last) {
            remember(last)
            return last
        }
        let location = await requestUpdatingLocation()
        guard let location, Self.isUsableFix(location) else { return nil }
        remember(location)
        return location
    }

    /// A live fix only when she already allowed location — never shows the prompt.
    func fixIfAlreadyAuthorized() async -> CLLocation? {
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            return await currentFix()
        default:
            return nil
        }
    }

    /// Last GPS pin we can use as an MKLocalSearch region. Does not request
    /// permission or wait for a fresh fix — nil is fine; the resolver has Home
    /// and a default region after this.
    func lastKnownForSearch() -> CLLocation? {
        if let cached, Self.hasSearchableCoordinate(cached.location) {
            return cached.location
        }
        if let last = manager.location, Self.hasSearchableCoordinate(last) {
            return last
        }
        return Self.persistedLastKnown()
    }

    static func persistLastKnown(_ location: CLLocation, defaults: UserDefaults = .standard) {
        guard hasSearchableCoordinate(location) else { return }
        defaults.set(location.coordinate.latitude, forKey: lastKnownLatitudeKey)
        defaults.set(location.coordinate.longitude, forKey: lastKnownLongitudeKey)
        defaults.set(location.timestamp.timeIntervalSince1970, forKey: lastKnownTimestampKey)
    }

    static func persistedLastKnown(
        now: Date = Date(),
        defaults: UserDefaults = .standard
    ) -> CLLocation? {
        guard defaults.object(forKey: lastKnownLatitudeKey) != nil,
              defaults.object(forKey: lastKnownLongitudeKey) != nil
        else { return nil }
        let latitude = defaults.double(forKey: lastKnownLatitudeKey)
        let longitude = defaults.double(forKey: lastKnownLongitudeKey)
        let timestamp = Date(timeIntervalSince1970: defaults.double(forKey: lastKnownTimestampKey))
        let location = CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: longitude),
            altitude: 0,
            horizontalAccuracy: 100,
            verticalAccuracy: -1,
            timestamp: timestamp
        )
        guard hasSearchableCoordinate(location),
              now.timeIntervalSince(timestamp) <= searchFixMaxAgeSeconds
        else { return nil }
        return location
    }

    static func hasSearchableCoordinate(_ location: CLLocation) -> Bool {
        guard CLLocationCoordinate2DIsValid(location.coordinate) else { return false }
        guard abs(location.coordinate.latitude) > 0.01
            || abs(location.coordinate.longitude) > 0.01
        else { return false }
        return location.horizontalAccuracy >= 0
    }

    /// A Core Location fix we will actually route from. Coordinates are not filtered by city.
    static func isUsableFix(_ location: CLLocation, now: Date = Date()) -> Bool {
        guard CLLocationCoordinate2DIsValid(location.coordinate) else { return false }
        guard location.horizontalAccuracy >= 0,
              location.horizontalAccuracy <= maxHorizontalAccuracy else {
            return false
        }
        return now.timeIntervalSince(location.timestamp) <= maxAgeSeconds
    }

    private func remember(_ location: CLLocation) {
        cached = (location, Date())
        Self.persistLastKnown(location)
    }

    private func ensureAuthorized() async -> Bool {
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            return true
        case .notDetermined:
            let status = await requestWhenInUse()
            return status == .authorizedWhenInUse || status == .authorizedAlways
        default:
            return false
        }
    }

    private func requestWhenInUse() async -> CLAuthorizationStatus {
        await withCheckedContinuation { continuation in
            if authorizationWaiter != nil {
                continuation.resume(returning: manager.authorizationStatus)
                return
            }
            authorizationWaiter = continuation
            manager.requestWhenInUseAuthorization()
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(8))
                await self?.finishAuthorization(
                    self?.manager.authorizationStatus ?? .denied,
                    allowingUndetermined: true
                )
            }
        }
    }

    private func requestUpdatingLocation() async -> CLLocation? {
        await withCheckedContinuation { continuation in
            locationWaiters.append(continuation)
            if locationWaiters.count == 1 {
                manager.startUpdatingLocation()
                timeoutTask?.cancel()
                timeoutTask = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(8))
                    await self?.finishLocation(nil)
                }
            }
        }
    }

    private func finishAuthorization(
        _ status: CLAuthorizationStatus,
        allowingUndetermined: Bool = false
    ) {
        guard authorizationWaiter != nil else { return }
        if status == .notDetermined && !allowingUndetermined { return }
        authorizationWaiter?.resume(returning: status)
        authorizationWaiter = nil
    }

    private func finishLocation(_ location: CLLocation?) {
        timeoutTask?.cancel()
        timeoutTask = nil
        manager.stopUpdatingLocation()
        let waiters = locationWaiters
        locationWaiters = []
        for waiter in waiters {
            waiter.resume(returning: location)
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            self.finishAuthorization(status)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        Task { @MainActor in
            guard Self.isUsableFix(location) else { return }
            self.finishLocation(location)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // `locationUnknown` is normal while the Simulator injection settles — keep listening.
        guard let error = error as? CLError, error.code == .denied else { return }
        Task { @MainActor in
            self.finishLocation(nil)
        }
    }
}
