import Foundation

struct Checkpoint: Codable, Identifiable, Hashable {
    enum Kind: String, Codable, CaseIterable {
        case start, aid, water, checkpoint, finish

        var label: String {
            switch self {
            case .start: return "Xuất phát"
            case .aid: return "Trạm (AS)"
            case .water: return "Trạm nước"
            case .checkpoint: return "Checkpoint"
            case .finish: return "Về đích"
            }
        }
        var badge: String {
            switch self {
            case .start: return "START"
            case .aid: return "AS"
            case .water: return "WS"
            case .checkpoint: return "CP"
            case .finish: return "FIN"
            }
        }
    }

    var id = UUID()
    var name: String
    var kind: Kind
    /// Mét dọc tuyến.
    var distance: Double
    /// COT tính bằng giây sau giờ mốc (`RaceConfig.scheduledStart`). nil = không có COT.
    var cutoffOffset: TimeInterval?
}

/// Cấu hình một tuyến đã import.
struct RaceConfig: Codable, Identifiable {
    var id = UUID()
    var name: String
    var importedAt = Date()
    /// Giờ mốc để tính COT (giờ xuất phát chính thức / wave cuối nếu BTC tính COT từ đó).
    var scheduledStart: Date
    var checkpoints: [Checkpoint]

    func cutoffDate(_ cp: Checkpoint) -> Date? { cp.cutoffOffset.map { scheduledStart.addingTimeInterval($0) } }

    mutating func sortCheckpoints() { checkpoints.sort { $0.distance < $1.distance } }

    /// Tạo cấu hình từ GPX: Start + waypoint nằm trên tuyến (≤ 400 m) + Finish.
    static func make(from gpx: GPXData, route: Route, now: Date = Date()) -> RaceConfig {
        var cps: [Checkpoint] = [Checkpoint(name: "Xuất phát", kind: .start, distance: 0)]
        for w in gpx.waypoints {
            let p = route.nearestOnRoute(lat: w.lat, lon: w.lon)
            guard p.offset <= 400, p.distance > 50, p.distance < route.totalDistance - 50 else { continue }
            cps.append(Checkpoint(name: w.name, kind: guessKind(name: w.name, type: w.type), distance: p.distance))
        }
        cps.append(Checkpoint(name: "Về đích", kind: .finish, distance: route.totalDistance))
        // Giờ mốc mặc định: đầu giờ tiếp theo.
        let cal = Calendar.current
        let next = cal.nextDate(after: now, matching: DateComponents(minute: 0), matchingPolicy: .nextTime) ?? now
        var c = RaceConfig(name: gpx.name, scheduledStart: next, checkpoints: cps)
        c.sortCheckpoints()
        return c
    }

    static func guessKind(name: String, type: String) -> Checkpoint.Kind {
        let n = name.lowercased(), t = type.lowercased()
        if t.contains("water") || n.hasPrefix("ws") || n.contains("water") || n.contains("nước") { return .water }
        if t.contains("aid") || t.contains("food") || n.range(of: #"^a[s]?\d"#, options: .regularExpression) != nil
            || n.contains("aid") { return .aid }
        return .checkpoint
    }
}

/// Tiến độ cuộc chạy trên một tuyến (lưu để mở lại app không mất).
struct RaceProgress: Codable {
    /// Giờ bạn thực sự xuất phát (tính thời gian đã chạy). nil = chưa xuất phát.
    var actualStart: Date?
    var tracking = false
    var arrivals: [UUID: Date] = [:]
    var lastPosition: Route.Position?
}

/// Cài đặt chung.
struct AppSettings: Codable, Equatable {
    var alertIntervalMin: Int = 5
    /// Dự kiến tới sớm hơn COT ít hơn mức này thì báo "sát COT".
    var warnBufferMin: Int = 20
    var voice = true
    var eco = false
    var offRouteMeters: Int = 80
    var useOnlineBaseMap = false
}
