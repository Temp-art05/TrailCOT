import Foundation

/// Lưu tuyến đã import: Application Support/Routes/<id>/{route.gpx, config.json, progress.json}.
/// (Documents để trống cho file của người dùng: hiện trong app Tệp → Trên iPhone → Trail COT.)
enum RouteStore {
    static var root: URL {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Routes", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    static func dir(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString, isDirectory: true) }

    private static let enc: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    private static let dec: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    /// Import một file GPX (từ Files/iCloud). Trả về cấu hình mới.
    static func importGPX(from url: URL) throws -> RaceConfig {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        let gpx = try GPXParser.parse(data: data, fallbackName: url.deletingPathExtension().lastPathComponent)
        let route = Route(name: gpx.name, points: gpx.points)
        let cfg = RaceConfig.make(from: gpx, route: route)
        try FileManager.default.createDirectory(at: dir(cfg.id), withIntermediateDirectories: true)
        try data.write(to: dir(cfg.id).appendingPathComponent("route.gpx"), options: .atomic)
        try save(cfg)
        return cfg
    }

    static func loadRoute(_ id: UUID) throws -> Route {
        let data = try Data(contentsOf: dir(id).appendingPathComponent("route.gpx"))
        let gpx = try GPXParser.parse(data: data, fallbackName: "Tuyến")
        return Route(name: gpx.name, points: gpx.points)
    }

    static func save(_ c: RaceConfig) throws {
        try enc.encode(c).write(to: dir(c.id).appendingPathComponent("config.json"), options: .atomic)
    }

    static func save(_ p: RaceProgress, id: UUID) {
        try? enc.encode(p).write(to: dir(id).appendingPathComponent("progress.json"), options: .atomic)
    }

    static func progress(_ id: UUID) -> RaceProgress {
        (try? dec.decode(RaceProgress.self, from: Data(contentsOf: dir(id).appendingPathComponent("progress.json"))))
            ?? RaceProgress()
    }

    static func all() -> [RaceConfig] {
        let ids = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return ids.compactMap { u in
            try? dec.decode(RaceConfig.self, from: Data(contentsOf: u.appendingPathComponent("config.json")))
        }.sorted { $0.importedAt > $1.importedAt }
    }

    static func delete(_ id: UUID) { try? FileManager.default.removeItem(at: dir(id)) }
}
