import Foundation

/// Đánh giá khả năng kịp COT.
struct Assessment {
    enum Level: Int, Comparable {
        case notStarted, gathering, ok, warn, danger, missed, finished, noCutoff
        static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
    }

    var level: Level
    /// Mốc tính pace: checkpoint vừa qua hoặc xuất phát.
    var refName = ""
    var refTime: Date?
    /// Giây / km-effort trên đoạn từ mốc tới hiện tại.
    var paceEffort: Double?
    /// Giây / km (quãng đường phẳng) trên đoạn đó.
    var paceFlat: Double?
    var segmentMeters: Double = 0
    /// COT đáng lo nhất phía trước (biên nhỏ nhất); không có pace thì là COT kế tiếp.
    var target: Checkpoint?
    var targetCutoff: Date?
    var targetETA: Date?
    var margin: TimeInterval?
    var metersToTarget: Double = 0
    /// Giây / km cần giữ (trung bình) để tới `target` đúng COT.
    var requiredPaceFlat: Double?
    var etas: [UUID: Date] = [:]
    var finishETA: Date?

    static let notStarted = Assessment(level: .notStarted)
}

enum PaceAnalyzer {
    /// Đoạn tối thiểu để tin pace của đoạn từ checkpoint trước.
    static let minSegmentMeters = 800.0
    static let minSegmentSeconds: TimeInterval = 10 * 60

    static func assess(route: Route, config: RaceConfig, progress: RaceProgress,
                       position: Route.Position?, now: Date, warnBuffer: TimeInterval) -> Assessment {
        guard let start = progress.actualStart, now >= start else { return .notStarted }
        let pos = position ?? route.position(atIndex: 0)
        let cps = config.checkpoints
        let finish = cps.last(where: { $0.kind == .finish })
        if let f = finish, progress.arrivals[f.id] != nil { return Assessment(level: .finished) }

        // Mốc: checkpoint gần nhất đã ghi giờ tới phía sau vị trí hiện tại; đoạn từ đó còn quá ngắn
        // thì lùi về checkpoint trước nữa, cuối cùng là xuất phát.
        var refs: [(name: String, pos: Route.Position, time: Date)] = [("xuất phát", route.position(atIndex: 0), start)]
        for cp in cps where cp.kind != .start && cp.distance <= pos.distance + 50 {
            if let t = progress.arrivals[cp.id], t <= now {
                refs.append((cp.name, route.position(atDistance: cp.distance), t))
            }
        }
        let ref = refs.last { pos.distance - $0.pos.distance >= minSegmentMeters
            && now.timeIntervalSince($0.time) >= minSegmentSeconds } ?? refs[0]
        let refPos = ref.pos, refTime = ref.time, refName = ref.name

        var a = Assessment(level: .gathering)
        a.refName = refName
        a.refTime = refTime
        let effNow = route.effort(at: pos)
        let dE = effNow - route.effort(at: refPos)
        let dT = now.timeIntervalSince(refTime)
        a.segmentMeters = max(0, pos.distance - refPos.distance)
        if a.segmentMeters >= minSegmentMeters, dT >= minSegmentSeconds, dE > 0 {
            a.paceEffort = dT / dE
            a.paceFlat = dT / (a.segmentMeters / 1000)
        }

        // ETA các checkpoint phía trước.
        let ahead = cps.filter { $0.distance > pos.distance && progress.arrivals[$0.id] == nil }
        if let pe = a.paceEffort {
            for cp in ahead {
                let e = route.effort(at: route.position(atDistance: cp.distance))
                a.etas[cp.id] = now.addingTimeInterval(pe * max(0, e - effNow))
            }
            if let f = finish { a.finishETA = a.etas[f.id] }
        }

        // COT phía trước: đã quá giờ mà chưa tới → missed.
        let cutoffs = ahead.compactMap { cp in config.cutoffDate(cp).map { (cp, $0) } }
        guard !cutoffs.isEmpty else { a.level = .noCutoff; return a }
        if let missed = cutoffs.first(where: { $0.1 < now }) {
            a.level = .missed
            fill(&a, missed.0, missed.1, pos: pos, now: now)
            return a
        }

        var chosen = cutoffs[0]
        if a.paceEffort != nil {
            chosen = cutoffs.min { ($0.1.timeIntervalSince(a.etas[$0.0.id]!)) < ($1.1.timeIntervalSince(a.etas[$1.0.id]!)) }!
        }
        fill(&a, chosen.0, chosen.1, pos: pos, now: now)
        if let eta = a.targetETA {
            let m = chosen.1.timeIntervalSince(eta)
            a.margin = m
            a.level = m < 0 ? .danger : (m < warnBuffer ? .warn : .ok)
        } else {
            a.level = .gathering
        }
        return a
    }

    private static func fill(_ a: inout Assessment, _ cp: Checkpoint, _ cutoff: Date, pos: Route.Position, now: Date) {
        a.target = cp
        a.targetCutoff = cutoff
        a.targetETA = a.etas[cp.id]
        a.metersToTarget = max(0, cp.distance - pos.distance)
        let left = cutoff.timeIntervalSince(now)
        if a.metersToTarget > 0, left > 0 { a.requiredPaceFlat = left / (a.metersToTarget / 1000) }
    }
}

enum Fmt {
    static let tz = TimeZone.current

    static func clock(_ d: Date?) -> String {
        guard let d else { return "--:--" }
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: d)
    }

    static func dayClock(_ d: Date?) -> String {
        guard let d else { return "--" }
        let f = DateFormatter()
        f.dateFormat = "HH:mm dd/MM"
        return f.string(from: d)
    }

    /// 1:05:09 hoặc 5:09
    static func duration(_ s: TimeInterval, seconds: Bool = true) -> String {
        let v = Int(abs(s).rounded())
        let h = v / 3600, m = (v % 3600) / 60, sec = v % 60
        if !seconds { return h > 0 ? "\(h)h\(String(format: "%02d", m))" : "\(m)p" }
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }

    /// "12:30/km"
    static func pace(_ s: Double?) -> String {
        guard let s, s.isFinite, s > 0, s < 6 * 3600 else { return "--" }
        let v = Int(s.rounded())
        return String(format: "%d:%02d/km", v / 60, v % 60)
    }

    static func km(_ m: Double, digits: Int = 1) -> String {
        String(format: "%.\(digits)f km", m / 1000).replacingOccurrences(of: ".", with: ",")
    }

    static func margin(_ m: TimeInterval) -> String {
        m >= 0 ? "sớm \(duration(m, seconds: false))" : "trễ \(duration(m, seconds: false))"
    }
}
