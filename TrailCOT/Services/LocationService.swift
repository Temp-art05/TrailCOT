import CoreLocation

/// GPS chạy nền khi đang theo dõi cuộc chạy. Không có mạng vẫn chạy (GPS thuần).
final class LocationService: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var background: CLBackgroundActivitySession?
    var onLocation: ((CLLocation) -> Void)?
    var onAuthChange: ((CLAuthorizationStatus) -> Void)?
    private(set) var running = false

    override init() {
        super.init()
        manager.delegate = self
        manager.activityType = .fitness
        manager.pausesLocationUpdatesAutomatically = false
    }

    var authorization: CLAuthorizationStatus { manager.authorizationStatus }

    func requestPermission() { manager.requestWhenInUseAuthorization() }

    /// eco: giảm độ chính xác + thưa cập nhật, đổi lại tốn ít pin hơn (vị trí có thể lệch vài chục mét).
    func start(eco: Bool) {
        configure(eco: eco)
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        if background == nil { background = CLBackgroundActivitySession() }
        manager.startUpdatingLocation()
        running = true
    }

    func configure(eco: Bool) {
        manager.desiredAccuracy = eco ? kCLLocationAccuracyHundredMeters : kCLLocationAccuracyNearestTenMeters
        manager.distanceFilter = eco ? 40 : 15
    }

    func stop() {
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
        background?.invalidate()
        background = nil
        running = false
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        for l in locations { onLocation?(l) }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        onAuthChange?(manager.authorizationStatus)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}
