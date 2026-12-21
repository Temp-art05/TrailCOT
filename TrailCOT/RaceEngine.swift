import CoreLocation
import Foundation
import SwiftUI

@MainActor
final class RaceEngine: ObservableObject {
    // Tuyến đang chọn
    @Published private(set) var config: RaceConfig?
    @Published private(set) var route: Route?
    @Published private(set) var progress = RaceProgress()
    @Published private(set) var routes: [RaceConfig] = []

    // Trạng thái trực tiếp
    @Published private(set) var position: Route.Position?
    @Published private(set) var lastFix: CLLocation?
    @Published private(set) var assessment = Assessment.notStarted
    @Published private(set) var offRoute = false
    @Published var settings: AppSettings { didSet { settingsChanged(oldValue) } }
    @Published var errorMessage: String?

    private let location = LocationService()
    let alerts = AlertService()
    private var timer: Timer?
    private var lastPaceAlert: Date?
    private var lastAlertLevel: Assessment.Level = .notStarted
    private var offRouteCount = 0
    private var lastOffRouteAlert: Date?
    private var lastSave = Date.distantPast
    /// Đang hiển thị trên màn hình (không ở nền) — chỉ khi đó mới cập nhật @Published theo từng fix GPS.
    var foreground = true

    private static let settingsKey = "settings.v1"
    private static let activeKey = "activeRoute.v1"

    init() {
        settings = (UserDefaults.standard.data(forKey: Self.settingsKey))
            .flatMap { try? JSONDecoder().decode(AppSettings.self, from: $0) } ?? AppSettings()
        alerts.voiceEnabled = settings.voice
        location.onLocation = { [weak self] l in Task { @MainActor in self?.handle(l) } }
        reloadRoutes()
        if let s = UserDefaults.standard.string(forKey: Self.activeKey), let id = UUID(uuidString: s) {
            select(id)
        }
        #if DEBUG
        // Chỉ để test trên simulator: SIMCTL_CHILD_TRAILCOT_IMPORT=<đường dẫn gpx>.
        if let path = ProcessInfo.processInfo.environment["TRAILCOT_IMPORT"], routes.isEmpty {
            importGPX(URL(fileURLWithPath: path))
        }
        #endif
        if progress.tracking { startTracking() }
    }

    // MARK: Tuyến

    func reloadRoutes() { routes = RouteStore.all() }

    func importGPX(_ url: URL) {
        do {
            let c = try RouteStore.importGPX(from: url)
            reloadRoutes()
            select(c.id)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func select(_ id: UUID) {
        guard let c = routes.first(where: { $0.id == id }) else { return }
        if progress.tracking { stopTracking() }
        do {
            route = try RouteStore.loadRoute(id)
            config = c
            progress = RouteStore.progress(id)
            progress.tracking = false
            position = progress.lastPosition
            UserDefaults.standard.set(id.uuidString, forKey: Self.activeKey)
            evaluate(now: Date(), allowAlerts: false)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func deleteRoute(_ id: UUID) {
        if config?.id == id {
            stopTracking()
            config = nil
            route = nil
            position = nil
            progress = RaceProgress()
            UserDefaults.standard.removeObject(forKey: Self.activeKey)
        }
        RouteStore.delete(id)
        reloadRoutes()
    }

    func updateConfig(_ change: (inout RaceConfig) -> Void) {
        guard var c = config else { return }
        change(&c)
        c.sortCheckpoints()
        config = c
        try? RouteStore.save(c)
        reloadRoutes()
        evaluate(now: Date(), allowAlerts: false)
    }

    // MARK: Cuộc chạy

    /// Bật GPS theo dõi. Chưa có giờ xuất phát thì lấy giờ hiện tại.
    func startTracking() {
        guard config != nil else { return }
        alerts.requestPermission()
        progress.tracking = true
        if progress.actualStart == nil { progress.actualStart = Date() }
        location.start(eco: settings.eco)
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.evaluate(now: Date(), allowAlerts: true) }
        }
        persist(force: true)
        evaluate(now: Date(), allowAlerts: false)
    }

    func stopTracking() {
        location.stop()
        timer?.invalidate()
        timer = nil
        progress.tracking = false
        persist(force: true)
    }

    func setActualStart(_ d: Date?) {
        progress.actualStart = d
        persist(force: true)
        evaluate(now: Date(), allowAlerts: false)
    }

    /// Chạy thử: dời giờ mốc COT và giờ xuất phát về bây giờ (COT dời theo).
    func startTestRunNow() {
        let now = Date()
        updateConfig { $0.scheduledStart = now }
        progress.arrivals = [:]
        progress.actualStart = now
        lastPaceAlert = nil
        lastAlertLevel = .notStarted
        startTracking()
    }

    func resetProgress() {
        stopTracking()
        progress = RaceProgress()
        position = nil
        assessment = .notStarted
        lastPaceAlert = nil
        lastAlertLevel = .notStarted
        persist(force: true)
    }

    func markArrived(_ cp: Checkpoint, at date: Date = Date()) {
        progress.arrivals[cp.id] = date
        persist(force: true)
        evaluate(now: Date(), allowAlerts: false)
    }

    func clearArrival(_ cp: Checkpoint) {
        progress.arrivals[cp.id] = nil
        persist(force: true)
        evaluate(now: Date(), allowAlerts: false)
    }

    // MARK: GPS

    private func handle(_ l: CLLocation) {
        guard let route, let config else { return }
        let maxAcc: Double = settings.eco ? 150 : 60
        guard l.horizontalAccuracy >= 0, l.horizontalAccuracy <= maxAcc else {
            if foreground { lastFix = l }
            return
        }
        // Chưa có vị trí trước thì coi như đang ở đầu tuyến (tuyến vòng: tránh khớp nhầm vào đích).
        let p = route.match(lat: l.coordinate.latitude, lon: l.coordinate.longitude,
                            hint: progress.lastPosition ?? route.position(atIndex: 0))
        let now = l.timestamp

        // Lệch tuyến: 2 fix liên tiếp xa hơn ngưỡng (cộng sai số GPS).
        let limit = Double(settings.offRouteMeters) + min(l.horizontalAccuracy, 40)
        if p.offset > limit { offRouteCount += 1 } else { offRouteCount = 0 }
        let isOff = offRouteCount >= 2
        if isOff != offRoute { offRoute = isOff }
        if isOff, progress.actualStart.map({ now >= $0 }) == true,
           lastOffRouteAlert.map({ now.timeIntervalSince($0) > 180 }) ?? true {
            lastOffRouteAlert = now
            alerts.notify(id: "offroute", title: "Lệch tuyến \(Int(p.offset)) m",
                          body: "Kiểm tra lại đường đi, tuyến gần nhất ở \(Fmt.km(p.distance)).",
                          speak: "Chú ý, bạn đang lệch tuyến \(Int(p.offset)) mét.")
        }

        // Chỉ nhận vị trí trên tuyến khi đủ gần (lạc đường thì giữ tiến độ cũ).
        if p.offset <= 250 {
            progress.lastPosition = p
            if foreground || position == nil { position = p }
            autoArrive(p, config: config, at: now)
        }
        if foreground { lastFix = l }
        persist(force: false)
        evaluate(now: now, allowAlerts: true)
    }

    /// Tự ghi giờ tới checkpoint khi đi qua (bỏ qua start). Các checkpoint bị bỏ sót phía sau cũng ghi luôn.
    private func autoArrive(_ p: Route.Position, config: RaceConfig, at now: Date) {
        guard let start = progress.actualStart, now >= start else { return }
        for cp in config.checkpoints where cp.kind != .start && progress.arrivals[cp.id] == nil
            && p.distance >= cp.distance - 40 && p.distance - cp.distance < 3_000 {
            progress.arrivals[cp.id] = now
            persist(force: true)
            var body = "\(Fmt.km(cp.distance)) lúc \(Fmt.clock(now))."
            var speak = "Đã tới \(cp.name)."
            if let cot = config.cutoffDate(cp) {
                let m = cot.timeIntervalSince(now)
                body += " COT \(Fmt.clock(cot)): \(Fmt.margin(m))."
                speak += m >= 0 ? " Sớm hơn COT \(spoken(m))." : " Đã trễ COT \(spoken(-m))."
            }
            if let next = config.checkpoints.first(where: { $0.distance > cp.distance + 1 }) {
                body += " Tiếp: \(next.name) cách \(Fmt.km(next.distance - cp.distance))."
            }
            alerts.notify(id: "arrive-\(cp.id)", title: "Tới \(cp.name)", body: body, speak: speak)
        }
    }

    // MARK: Đánh giá + cảnh báo

    func evaluate(now: Date, allowAlerts: Bool) {
        guard let route, let config else { assessment = .notStarted; return }
        let a = PaceAnalyzer.assess(route: route, config: config, progress: progress,
                                    position: progress.lastPosition, now: now,
                                    warnBuffer: TimeInterval(settings.warnBufferMin * 60))
        if foreground || a.level != assessment.level { assessment = a }
        guard allowAlerts, progress.tracking else { return }

        let bad: Set<Assessment.Level> = [.warn, .danger, .missed]
        guard bad.contains(a.level) else { lastAlertLevel = a.level; return }
        let interval = TimeInterval(settings.alertIntervalMin * 60)
        let worse = a.level > lastAlertLevel && lastAlertLevel != .notStarted && a.level != .warn
        let due = lastPaceAlert.map { now.timeIntervalSince($0) >= interval } ?? true
        guard due || worse else { return }
        lastPaceAlert = now
        lastAlertLevel = a.level
        sendPaceAlert(a)
    }

    private func sendPaceAlert(_ a: Assessment) {
        guard let cp = a.target, let cot = a.targetCutoff else { return }
        let need = a.requiredPaceFlat.map { "Cần trung bình ≤ \(Fmt.pace($0)) cho \(Fmt.km(a.metersToTarget)) còn lại." } ?? ""
        switch a.level {
        case .missed:
            alerts.notify(id: "pace", title: "Đã quá COT \(cp.name) (\(Fmt.clock(cot)))",
                          body: "Còn \(Fmt.km(a.metersToTarget)) tới \(cp.name). Báo BTC/marshal gần nhất.",
                          speak: "Đã quá giờ cắt \(cp.name).")
        case .danger, .warn:
            let eta = Fmt.clock(a.targetETA)
            let m = a.margin ?? 0
            let title = a.level == .danger ? "Chậm! Dự kiến trễ COT \(cp.name)" : "Sát COT \(cp.name)"
            let body = "Dự kiến tới \(eta), COT \(Fmt.clock(cot)) (\(Fmt.margin(m))). Pace từ \(a.refName): \(Fmt.pace(a.paceFlat)). \(need)"
            let speak = a.level == .danger
                ? "Chú ý. Với tốc độ hiện tại bạn sẽ tới \(cp.name) trễ \(spoken(-m)) so với COT. Cần tăng tốc."
                : "Chú ý. Bạn chỉ sớm hơn COT \(cp.name) \(spoken(m)). Giữ tốc độ, đừng nghỉ lâu."
            alerts.notify(id: "pace", title: title, body: body, speak: speak)
        default: break
        }
    }

    private func spoken(_ s: TimeInterval) -> String {
        let m = Int((abs(s) / 60).rounded())
        return m >= 60 ? "\(m / 60) giờ \(m % 60) phút" : "\(m) phút"
    }

    // MARK: Lưu + cài đặt

    private func persist(force: Bool) {
        guard let id = config?.id else { return }
        let now = Date()
        guard force || now.timeIntervalSince(lastSave) > 60 else { return }
        lastSave = now
        RouteStore.save(progress, id: id)
    }

    private func settingsChanged(_ old: AppSettings) {
        if let d = try? JSONEncoder().encode(settings) { UserDefaults.standard.set(d, forKey: Self.settingsKey) }
        alerts.voiceEnabled = settings.voice
        if settings.eco != old.eco, location.running { location.configure(eco: settings.eco) }
        evaluate(now: Date(), allowAlerts: false)
    }

    /// App ra nền / quay lại: khi quay lại thì đẩy trạng thái mới nhất lên giao diện.
    func setForeground(_ fg: Bool) {
        foreground = fg
        if fg {
            position = progress.lastPosition
            evaluate(now: Date(), allowAlerts: false)
        } else {
            persist(force: true)
        }
    }

    var locationAuthorized: Bool {
        [.authorizedAlways, .authorizedWhenInUse].contains(location.authorization)
    }
}
