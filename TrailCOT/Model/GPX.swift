import Foundation

/// Kết quả đọc một file GPX: các điểm của tuyến (trk hoặc rte) và các waypoint.
struct GPXData {
    struct Point { var lat: Double; var lon: Double; var ele: Double? }
    struct Waypoint { var name: String; var lat: Double; var lon: Double; var type: String }

    var name: String
    var points: [Point]
    var waypoints: [Waypoint]
}

enum GPXError: LocalizedError {
    case unreadable(String)
    case tooFewPoints

    var errorDescription: String? {
        switch self {
        case .unreadable(let m): return "Không đọc được GPX: \(m)"
        case .tooFewPoints: return "File GPX không có tuyến (trk/rte) đủ điểm."
        }
    }
}

/// Đọc GPX 1.0/1.1: gom mọi trkpt (mọi trk, mọi trkseg nối liền). Không có trk thì dùng rtept.
/// `ele` không bắt buộc. Waypoint lấy name + type (hoặc sym/cmt nếu không có type).
final class GPXParser: NSObject, XMLParserDelegate {
    private var trk: [GPXData.Point] = []
    private var rte: [GPXData.Point] = []
    private var wpts: [GPXData.Waypoint] = []
    private var metaName: String?
    private var trkName: String?

    private var stack: [String] = []
    private var text = ""
    private var cur: (kind: String, lat: Double, lon: Double, ele: Double?, name: String, type: String)?

    static func parse(data: Data, fallbackName: String) throws -> GPXData {
        let p = GPXParser()
        let x = XMLParser(data: data)
        x.delegate = p
        x.shouldProcessNamespaces = false
        guard x.parse() else {
            throw GPXError.unreadable(x.parserError?.localizedDescription ?? "XML lỗi")
        }
        let pts = p.trk.count >= 2 ? p.trk : p.rte
        guard pts.count >= 2 else { throw GPXError.tooFewPoints }
        let name = [p.metaName, p.trkName, fallbackName]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty } ?? fallbackName
        return GPXData(name: name, points: pts, waypoints: p.wpts)
    }

    private func local(_ n: String) -> String {
        if let i = n.lastIndex(of: ":") { return String(n[n.index(after: i)...]).lowercased() }
        return n.lowercased()
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes: [String: String] = [:]) {
        let n = local(elementName)
        stack.append(n)
        text = ""
        if n == "trkpt" || n == "rtept" || n == "wpt",
           let la = attributes["lat"].flatMap(Double.init), let lo = attributes["lon"].flatMap(Double.init) {
            cur = (n, la, lo, nil, "", "")
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let n = local(elementName)
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let parent = stack.count >= 2 ? stack[stack.count - 2] : ""
        switch n {
        case "ele": cur?.ele = Double(t)
        case "name":
            if cur != nil { cur?.name = t }
            else if parent == "metadata" { metaName = t }
            else if parent == "trk", trkName == nil { trkName = t }
        case "type": if cur != nil { cur?.type = t }
        case "sym", "cmt": if cur != nil, cur?.type.isEmpty == true { cur?.type = t }
        case "trkpt", "rtept", "wpt":
            if let c = cur {
                if c.kind == "wpt" {
                    wpts.append(.init(name: c.name.isEmpty ? "Điểm \(wpts.count + 1)" : c.name, lat: c.lat, lon: c.lon, type: c.type))
                } else {
                    let p = GPXData.Point(lat: c.lat, lon: c.lon, ele: c.ele)
                    if c.kind == "trkpt" { trk.append(p) } else { rte.append(p) }
                }
            }
            cur = nil
        default: break
        }
        text = ""
        if !stack.isEmpty { stack.removeLast() }
    }
}
