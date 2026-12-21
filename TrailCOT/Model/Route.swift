import Foundation

/// Tuyến đã tính sẵn: toạ độ phẳng (m), quãng đường cộng dồn, D+/D- cộng dồn.
final class Route {
    let name: String
    let lats: [Double]
    let lons: [Double]
    let eles: [Double]
    let hasElevation: Bool
    /// Mét, cộng dồn từ điểm đầu.
    let cumDist: [Double]
    let cumGain: [Double]
    let cumLoss: [Double]
    private let xs: [Double]
    private let ys: [Double]
    private let lat0: Double
    private let lon0: Double
    private let kx: Double
    private let ky: Double

    var count: Int { lats.count }
    var totalDistance: Double { cumDist.last ?? 0 }
    var totalGain: Double { cumGain.last ?? 0 }
    var totalLoss: Double { cumLoss.last ?? 0 }

    init(name: String, points: [GPXData.Point]) {
        self.name = name
        // Bỏ điểm trùng liên tiếp.
        var pts: [GPXData.Point] = []
        for p in points where !(pts.last.map { $0.lat == p.lat && $0.lon == p.lon } ?? false) { pts.append(p) }
        let la = pts.map(\.lat), lo = pts.map(\.lon)
        lats = la
        lons = lo
        hasElevation = pts.contains { $0.ele != nil }
        // Điền ele thiếu bằng giá trị gần nhất.
        var e: [Double] = []
        var last = pts.first(where: { $0.ele != nil })?.ele ?? 0
        for p in pts { if let v = p.ele { last = v }; e.append(last) }
        eles = e

        let a0 = la.first ?? 0, o0 = lo.first ?? 0
        let fx = 111_320.0 * cos(a0 * .pi / 180), fy = 110_574.0
        lat0 = a0
        lon0 = o0
        kx = fx
        ky = fy
        xs = lo.map { ($0 - o0) * fx }
        ys = la.map { ($0 - a0) * fy }

        var d = [0.0], g = [0.0], l = [0.0]
        // D+/D-: làm mượt trung bình trượt 5 điểm (bớt nhiễu của track ghi bằng máy) rồi cộng dồn.
        let n = pts.count
        var sm = e
        if n > 5 { for i in 2..<(n - 2) { sm[i] = (e[i - 2] + e[i - 1] + e[i] + e[i + 1] + e[i + 2]) / 5 } }
        var gain = 0.0, loss = 0.0
        for i in 1..<max(n, 1) {
            d.append(d[i - 1] + Geo.haversine(la[i - 1], lo[i - 1], la[i], lo[i]))
            let diff = sm[i] - sm[i - 1]
            if diff > 0 { gain += diff } else { loss -= diff }
            g.append(gain)
            l.append(loss)
        }
        cumDist = d
        cumGain = g
        cumLoss = l
    }

    // MARK: Nội suy theo vị trí trên tuyến

    /// Vị trí trên tuyến: đoạn `index` → `index+1`, tỷ lệ `t` (0…1).
    struct Position: Codable, Equatable {
        var index: Int
        var t: Double
        /// Quãng đường dọc tuyến (m).
        var distance: Double
        /// Khoảng cách từ GPS tới tuyến (m).
        var offset: Double
    }

    func interp(_ a: [Double], _ p: Position) -> Double {
        let i = min(p.index, count - 1)
        let j = min(i + 1, count - 1)
        return a[i] + (a[j] - a[i]) * p.t
    }

    func position(atIndex i: Int) -> Position {
        Position(index: min(i, count - 1), t: 0, distance: cumDist[min(i, count - 1)], offset: 0)
    }

    /// Vị trí theo quãng đường (m).
    func position(atDistance d: Double) -> Position {
        let dd = max(0, min(d, totalDistance))
        var lo = 0, hi = count - 1
        while hi - lo > 1 { let m = (lo + hi) / 2; if cumDist[m] <= dd { lo = m } else { hi = m } }
        let seg = cumDist[hi] - cumDist[lo]
        return Position(index: lo, t: seg > 0 ? (dd - cumDist[lo]) / seg : 0, distance: dd, offset: 0)
    }

    func gain(at p: Position) -> Double { interp(cumGain, p) }
    func loss(at p: Position) -> Double { interp(cumLoss, p) }
    func elevation(at p: Position) -> Double { interp(eles, p) }
    func coordinate(at p: Position) -> (lat: Double, lon: Double) { (interp(lats, p), interp(lons, p)) }

    /// "km-effort" = km + D+/100: thước đo công sức dùng để dự báo thời gian trên địa hình đồi núi.
    func effort(at p: Position) -> Double { p.distance / 1000 + gain(at: p) / 100 }

    // MARK: Khớp GPS vào tuyến

    private func project(_ lat: Double, _ lon: Double) -> (Double, Double) {
        ((lon - lon0) * kx, (lat - lat0) * ky)
    }

    private func foot(_ px: Double, _ py: Double, _ i: Int) -> (t: Double, d2: Double) {
        let ax = xs[i], ay = ys[i], vx = xs[i + 1] - ax, vy = ys[i + 1] - ay
        let len2 = vx * vx + vy * vy
        let t = len2 > 0 ? max(0, min(1, ((px - ax) * vx + (py - ay) * vy) / len2)) : 0
        let dx = ax + vx * t - px, dy = ay + vy * t - py
        return (t, dx * dx + dy * dy)
    }

    private func pos(_ i: Int, _ t: Double, _ d2: Double) -> Position {
        Position(index: i, t: t, distance: cumDist[i] + (cumDist[i + 1] - cumDist[i]) * t, offset: sqrt(d2))
    }

    /// Đoạn gần GPS nhất; `prefer` = quãng đường của vị trí trước (m).
    private func nearest(_ px: Double, _ py: Double, in range: ClosedRange<Int>, prefer: Double? = nil) -> Position {
        var bestI = range.lowerBound, bestT = 0.0, bestD2 = Double.infinity
        for i in range {
            let f = foot(px, py, i)
            if f.d2 < bestD2 { bestD2 = f.d2; bestI = i; bestT = f.t }
        }
        var best = pos(bestI, bestT, bestD2)
        // Đoạn gần nhất cách vị trí trước > 1 km (thường là chiều về của đoạn đi-về): nếu có đoạn gần
        // ngang ngửa mà liền mạch hơn thì lấy đoạn đó.
        guard let prefer, abs(best.distance - prefer) > 1_000 else { return best }
        let lim = pow(best.offset + 30, 2)
        var bestGap = abs(best.distance - prefer)
        for i in range {
            let f = foot(px, py, i)
            guard f.d2 <= lim else { continue }
            let p = pos(i, f.t, f.d2)
            let gap = abs(p.distance - prefer)
            if gap < bestGap { bestGap = gap; best = p }
        }
        return best
    }

    /// Khớp toạ độ vào tuyến. Có `hint` (vị trí trước) thì ưu tiên tìm quanh đó (lùi 1,5 km, tiến 8 km)
    /// để tuyến đi qua một chỗ hai lần không bị nhảy lượt. Lạc xa quá thì tìm toàn tuyến.
    func match(lat: Double, lon: Double, hint: Position?) -> Position {
        let (px, py) = project(lat, lon)
        let last = count - 2
        guard last >= 0 else { return position(atIndex: 0) }
        guard let h = hint else { return nearest(px, py, in: 0...last) }
        let lo = position(atDistance: h.distance - 1_500).index
        let hi = min(last, position(atDistance: h.distance + 8_000).index + 1)
        let local = nearest(px, py, in: lo...max(lo, hi), prefer: h.distance)
        if local.offset <= 250 { return local }
        let global = nearest(px, py, in: 0...last)
        return global.offset < local.offset * 0.5 ? global : local
    }

    /// Điểm gần nhất trên toàn tuyến (dùng đặt checkpoint từ waypoint).
    func nearestOnRoute(lat: Double, lon: Double) -> Position {
        let (px, py) = project(lat, lon)
        return nearest(px, py, in: 0...max(0, count - 2))
    }

    /// Ô giới hạn (minLat, maxLat, minLon, maxLon).
    var bounds: (Double, Double, Double, Double) {
        (lats.min() ?? 0, lats.max() ?? 0, lons.min() ?? 0, lons.max() ?? 0)
    }
}

enum Geo {
    static func haversine(_ la1: Double, _ lo1: Double, _ la2: Double, _ lo2: Double) -> Double {
        let r = 6_371_000.0
        let p1 = la1 * .pi / 180, p2 = la2 * .pi / 180
        let dp = p2 - p1, dl = (lo2 - lo1) * .pi / 180
        let h = sin(dp / 2) * sin(dp / 2) + cos(p1) * cos(p2) * sin(dl / 2) * sin(dl / 2)
        return 2 * r * asin(min(1, sqrt(h)))
    }
}
