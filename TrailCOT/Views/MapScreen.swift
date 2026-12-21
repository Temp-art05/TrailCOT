import MapKit
import SwiftUI

struct MapScreen: View {
    @EnvironmentObject var engine: RaceEngine
    /// Chỉ hiện vị trí/đi theo khi tab đang mở (đỡ tốn pin).
    var visible: Bool
    @State private var follow = true
    @State private var fitToken = 0

    var body: some View {
        ZStack(alignment: .topTrailing) {
            if let route = engine.route, let config = engine.config {
                TrailMapView(route: route, config: config, arrivals: engine.progress.arrivals,
                             showUser: visible, follow: $follow, fitToken: fitToken,
                             online: engine.settings.useOnlineBaseMap)
                    .ignoresSafeArea(edges: .top)
                VStack(spacing: 10) {
                    mapButton(follow ? "location.fill" : "location") { follow = true }
                    mapButton("arrow.up.left.and.arrow.down.right") { follow = false; fitToken += 1 }
                }
                .padding()
                VStack {
                    Spacer()
                    if let p = engine.position {
                        HStack {
                            Text(Fmt.km(p.distance)).bold()
                            if engine.offRoute { Text("· lệch \(Int(p.offset)) m").foregroundStyle(.orange).bold() }
                            Spacer()
                            if let n = config.checkpoints.first(where: { $0.distance > p.distance + 20 }) {
                                Text("\(n.name): \(Fmt.km(n.distance - p.distance))").lineLimit(1)
                            }
                        }
                        .font(.subheadline.monospacedDigit())
                        .padding(10)
                        .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 10))
                        .padding(.horizontal).padding(.bottom, 8)
                    }
                }
            } else {
                ContentUnavailableView("Chưa có tuyến", systemImage: "map", description: Text("Import GPX ở tab Tuyến."))
            }
        }
    }

    private func mapButton(_ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.title3).frame(width: 44, height: 44)
                .background(.black.opacity(0.7), in: Circle())
        }
    }
}

struct TrailMapView: UIViewRepresentable {
    let route: Route
    let config: RaceConfig
    let arrivals: [UUID: Date]
    let showUser: Bool
    @Binding var follow: Bool
    let fitToken: Int
    let online: Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> MKMapView {
        let m = MKMapView()
        m.delegate = context.coordinator
        m.showsCompass = true
        m.showsScale = true
        m.pointOfInterestFilter = .excludingAll
        m.overrideUserInterfaceStyle = .dark
        m.cameraZoomRange = MKMapView.CameraZoomRange(maxCenterCoordinateDistance: 400_000)
        context.coordinator.install(on: m)
        context.coordinator.fit(m, animated: false)
        return m
    }

    func updateUIView(_ m: MKMapView, context: Context) {
        let c = context.coordinator
        c.parent = self
        if c.routeID != config.id || c.cpSignature != signature { c.install(on: m); c.fit(m, animated: false) }
        c.overlay?.allowNetwork = online
        if m.showsUserLocation != showUser { m.showsUserLocation = showUser }
        let mode: MKUserTrackingMode = (showUser && follow) ? .follow : .none
        if m.userTrackingMode != mode { m.setUserTrackingMode(mode, animated: true) }
        if c.lastFit != fitToken { c.lastFit = fitToken; c.fit(m, animated: true) }
    }

    var signature: String {
        config.checkpoints.map { "\($0.id)\($0.name)\(Int($0.distance))\($0.cutoffOffset ?? -1)\(arrivals[$0.id] != nil)" }.joined()
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var parent: TrailMapView
        var routeID: UUID?
        var cpSignature = ""
        var lastFit = 0
        var overlay: OfflineTileOverlay?

        init(_ p: TrailMapView) { parent = p }

        func install(on m: MKMapView) {
            m.removeOverlays(m.overlays)
            m.removeAnnotations(m.annotations.filter { !($0 is MKUserLocation) })
            let o = OfflineTileOverlay()
            o.allowNetwork = parent.online
            overlay = o
            m.addOverlay(o, level: .aboveLabels)
            let r = parent.route
            var coords = (0..<r.count).map { CLLocationCoordinate2D(latitude: r.lats[$0], longitude: r.lons[$0]) }
            m.addOverlay(MKPolyline(coordinates: &coords, count: coords.count), level: .aboveLabels)
            for cp in parent.config.checkpoints {
                let c = r.coordinate(at: r.position(atDistance: cp.distance))
                let a = CPAnnotation(cp: cp, cutoff: parent.config.cutoffDate(cp), arrived: parent.arrivals[cp.id] != nil)
                a.coordinate = CLLocationCoordinate2D(latitude: c.lat, longitude: c.lon)
                m.addAnnotation(a)
            }
            routeID = parent.config.id
            cpSignature = parent.signature
        }

        func fit(_ m: MKMapView, animated: Bool) {
            let (a, b, c, d) = parent.route.bounds
            let rect = MKMapRect(
                origin: MKMapPoint(CLLocationCoordinate2D(latitude: b, longitude: c)),
                size: MKMapSize(width: 0, height: 0)
            ).union(MKMapRect(origin: MKMapPoint(CLLocationCoordinate2D(latitude: a, longitude: d)), size: .init(width: 0, height: 0)))
            m.setVisibleMapRect(rect, edgePadding: UIEdgeInsets(top: 60, left: 30, bottom: 80, right: 30), animated: animated)
        }

        func mapView(_ m: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let t = overlay as? MKTileOverlay { return MKTileOverlayRenderer(tileOverlay: t) }
            if let p = overlay as? MKPolyline {
                let r = MKPolylineRenderer(polyline: p)
                r.strokeColor = UIColor.systemPink
                r.lineWidth = 4
                return r
            }
            return MKOverlayRenderer(overlay: overlay)
        }

        func mapView(_ m: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard let a = annotation as? CPAnnotation else { return nil }
            let v = MKMarkerAnnotationView(annotation: a, reuseIdentifier: "cp")
            v.canShowCallout = true
            v.displayPriority = .required
            v.glyphText = a.cp.kind.badge
            v.markerTintColor = a.arrived ? .systemGray
                : (a.cutoff != nil ? .systemRed : (a.cp.kind == .water ? .systemBlue : .systemOrange))
            return v
        }

        func mapView(_ m: MKMapView, didChange mode: MKUserTrackingMode, animated: Bool) {
            // Người dùng kéo bản đồ → tắt đi theo.
            if mode == .none, parent.follow, parent.showUser {
                DispatchQueue.main.async { self.parent.follow = false }
            }
        }
    }
}

final class CPAnnotation: NSObject, MKAnnotation {
    let cp: Checkpoint
    let cutoff: Date?
    let arrived: Bool
    dynamic var coordinate = CLLocationCoordinate2D()
    var title: String? { cp.name }
    var subtitle: String? {
        var s = Fmt.km(cp.distance)
        if let c = cutoff { s += " · COT \(Fmt.clock(c))" }
        return s
    }

    init(cp: Checkpoint, cutoff: Date?, arrived: Bool) {
        self.cp = cp
        self.cutoff = cutoff
        self.arrived = arrived
    }
}
