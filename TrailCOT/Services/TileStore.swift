import Foundation
import MapKit

/// Kho tile bản đồ offline (OpenTopoMap) trong Application Support/Tiles/z/x/y.png, dùng chung mọi tuyến.
final class TileStore {
    static let shared = TileStore()
    static let minZoom = 10
    static let maxZoom = 17
    static let templateHosts = ["a", "b", "c"]

    let root: URL

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        root = base.appendingPathComponent("Tiles", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var r = root
        var v = URLResourceValues()
        v.isExcludedFromBackup = true
        try? r.setResourceValues(v)
    }

    func url(z: Int, x: Int, y: Int) -> URL {
        root.appendingPathComponent("\(z)/\(x)/\(y).png")
    }

    func has(z: Int, x: Int, y: Int) -> Bool {
        FileManager.default.fileExists(atPath: url(z: z, x: x, y: y).path)
    }

    func data(z: Int, x: Int, y: Int) -> Data? {
        try? Data(contentsOf: url(z: z, x: x, y: y))
    }

    func save(_ d: Data, z: Int, x: Int, y: Int) throws {
        let u = url(z: z, x: x, y: y)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try d.write(to: u, options: .atomic)
    }

    var diskBytes: Int64 {
        guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let u as URL in e { total += Int64((try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        return total
    }

    func deleteAll() {
        try? FileManager.default.removeItem(at: root)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    // MARK: Danh sách tile cần cho một tuyến

    struct TileKey: Hashable { let z: Int, x: Int, y: Int }

    static func tile(lat: Double, lon: Double, z: Int) -> (Int, Int) {
        let n = Double(1 << z)
        let x = Int((lon + 180) / 360 * n)
        let r = lat * .pi / 180
        let y = Int((1 - asinh(tan(r)) / .pi) / 2 * n)
        return (x, y)
    }

    /// z10–13: cả vùng bao quanh tuyến (+3 km); z14–17: hành lang dọc tuyến (rộng dần khi zoom nhỏ).
    static func tiles(for route: Route) -> [TileKey] {
        var set = Set<TileKey>()
        let (minLat, maxLat, minLon, maxLon) = route.bounds
        let m = 0.03
        for z in minZoom...13 {
            let (x0, y0) = tile(lat: maxLat + m, lon: minLon - m, z: z)
            let (x1, y1) = tile(lat: minLat - m, lon: maxLon + m, z: z)
            for x in x0...x1 { for y in y0...y1 { set.insert(TileKey(z: z, x: x, y: y)) } }
        }
        let buf: [Int: Double] = [14: 0.012, 15: 0.008, 16: 0.006, 17: 0.004]
        // Lấy mẫu dọc tuyến mỗi ~100 m.
        var samples: [(Double, Double)] = []
        var next = 0.0
        for i in 0..<route.count where route.cumDist[i] >= next || i == route.count - 1 {
            samples.append((route.lats[i], route.lons[i]))
            next = route.cumDist[i] + 100
        }
        for z in 14...maxZoom {
            let b = buf[z]!
            for (la, lo) in samples {
                for dla in [-b, 0, b] { for dlo in [-b, 0, b] {
                    let (x, y) = tile(lat: la + dla, lon: lo + dlo, z: z)
                    set.insert(TileKey(z: z, x: x, y: y))
                } }
            }
        }
        return set.sorted { ($0.z, $0.x, $0.y) < ($1.z, $1.x, $1.y) }
    }
}

/// Tải tile cho một tuyến: tuần tự, nghỉ ngắn giữa các request (tôn trọng máy chủ OpenTopoMap).
@MainActor
final class TileDownloader: ObservableObject {
    @Published var total = 0
    @Published var done = 0
    @Published var failed = 0
    @Published var running = false
    @Published var message: String?

    private var task: Task<Void, Never>?

    func missingCount(for route: Route) -> (missing: Int, total: Int) {
        let all = TileStore.tiles(for: route)
        let miss = all.filter { !TileStore.shared.has(z: $0.z, x: $0.x, y: $0.y) }.count
        return (miss, all.count)
    }

    func start(route: Route) {
        guard !running else { return }
        let keys = TileStore.tiles(for: route).filter { !TileStore.shared.has(z: $0.z, x: $0.x, y: $0.y) }
        total = keys.count
        done = 0
        failed = 0
        message = nil
        guard !keys.isEmpty else { message = "Đã có đủ bản đồ offline cho tuyến này."; return }
        running = true
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 20
        cfg.httpAdditionalHeaders = ["User-Agent": "TrailCOT/1.0 (personal offline trail map)"]
        let session = URLSession(configuration: cfg)
        task = Task { [weak self] in
            for (i, k) in keys.enumerated() {
                if Task.isCancelled { break }
                let host = TileStore.templateHosts[i % 3]
                let url = URL(string: "https://\(host).tile.opentopomap.org/\(k.z)/\(k.x)/\(k.y).png")!
                var ok = false
                for attempt in 0..<3 where !ok {
                    if attempt > 0 { try? await Task.sleep(nanoseconds: 1_000_000_000) }
                    if let (d, r) = try? await session.data(from: url), (r as? HTTPURLResponse)?.statusCode == 200, !d.isEmpty {
                        try? TileStore.shared.save(d, z: k.z, x: k.x, y: k.y)
                        ok = true
                    }
                }
                await MainActor.run {
                    guard let self else { return }
                    self.done += 1
                    if !ok { self.failed += 1 }
                }
                try? await Task.sleep(nanoseconds: 120_000_000)
            }
            await MainActor.run {
                guard let self else { return }
                self.running = false
                self.message = self.failed == 0 ? "Xong: đã tải \(self.done) tile."
                    : "Xong, lỗi \(self.failed) tile (bấm tải lại để thử lại tile lỗi)."
            }
        }
    }

    func cancel() {
        task?.cancel()
        running = false
        message = "Đã dừng. Bấm tải để tiếp tục phần còn thiếu."
    }
}

/// Lớp tile đọc từ kho offline. Thiếu tile (và cho phép online) thì tải rồi lưu luôn.
final class OfflineTileOverlay: MKTileOverlay {
    var allowNetwork = false
    private static let blank: Data = {
        let r = UIGraphicsImageRenderer(size: CGSize(width: 256, height: 256))
        return r.pngData { ctx in
            UIColor(white: 0.16, alpha: 1).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 256, height: 256))
        }
    }()

    init() {
        super.init(urlTemplate: nil)
        canReplaceMapContent = true
        minimumZ = TileStore.minZoom
        maximumZ = TileStore.maxZoom
        tileSize = CGSize(width: 256, height: 256)
    }

    override func loadTile(at path: MKTileOverlayPath, result: @escaping (Data?, Error?) -> Void) {
        if let d = TileStore.shared.data(z: path.z, x: path.x, y: path.y) { result(d, nil); return }
        guard allowNetwork else { result(Self.blank, nil); return }
        let host = TileStore.templateHosts[(path.x + path.y) % 3]
        var req = URLRequest(url: URL(string: "https://\(host).tile.opentopomap.org/\(path.z)/\(path.x)/\(path.y).png")!)
        req.setValue("TrailCOT/1.0 (personal offline trail map)", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 15
        URLSession.shared.dataTask(with: req) { d, r, _ in
            if let d, (r as? HTTPURLResponse)?.statusCode == 200 {
                try? TileStore.shared.save(d, z: path.z, x: path.x, y: path.y)
                result(d, nil)
            } else {
                result(Self.blank, nil)
            }
        }.resume()
    }
}
