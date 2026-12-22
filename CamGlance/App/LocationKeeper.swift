import CoreLocation

/// Keeps the app running during Drive Mode. Positions are ignored: never stored, never sent.
final class LocationKeeper: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published private(set) var status = CLAuthorizationStatus.notDetermined
    private let manager = CLLocationManager()
    private var session: CLBackgroundActivitySession?

    override init() {
        super.init()
        status = manager.authorizationStatus
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        manager.distanceFilter = 500
        manager.pausesLocationUpdatesAutomatically = false
        manager.activityType = .automotiveNavigation
    }

    var isAllowed: Bool { status == .authorizedAlways || status == .authorizedWhenInUse }

    func start() {
        if status == .notDetermined { manager.requestWhenInUseAuthorization() }
        manager.allowsBackgroundLocationUpdates = true
        manager.startUpdatingLocation()
        session = CLBackgroundActivitySession()
    }

    func stop() {
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
        session?.invalidate()
        session = nil
    }

    func askForAlways() { manager.requestAlwaysAuthorization() }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        status = manager.authorizationStatus
        if session != nil && isAllowed { manager.startUpdatingLocation() }
    }
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {}
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}
