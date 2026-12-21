import Charts
import SwiftUI

struct DashboardView: View {
    @EnvironmentObject var engine: RaceEngine
    var goToRoutes: () -> Void

    var body: some View {
        NavigationStack {
            Group {
                if let config = engine.config, let route = engine.route {
                    ScrollView {
                        VStack(spacing: 12) {
                            header(config)
                            if engine.offRoute { offRouteBanner }
                            CotCard(a: engine.assessment, config: config)
                            progressCard(route: route, config: config)
                            NextStationCard(route: route, config: config)
                            ProfileChart(route: route, config: config, position: engine.position)
                                .frame(height: 140)
                                .padding(12)
                                .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
                            gpsRow
                            trackingButton
                        }
                        .padding()
                    }
                } else {
                    ContentUnavailableView {
                        Label("Chưa có tuyến", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                    } description: {
                        Text("Import một file GPX để bắt đầu.")
                    } actions: {
                        Button("Mở tab Tuyến", action: goToRoutes).buttonStyle(.borderedProminent)
                    }
                }
            }
            .navigationTitle(engine.config?.name ?? "Trail COT")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func header(_ config: RaceConfig) -> some View {
        // Chỉ chạy đồng hồ mỗi giây khi màn hình đang hiện.
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            VStack(spacing: 2) {
                if let s = engine.progress.actualStart {
                    if ctx.date < s {
                        Text("Xuất phát sau").font(.caption).foregroundStyle(.secondary)
                        Text(Fmt.duration(s.timeIntervalSince(ctx.date))).font(.system(size: 48, weight: .bold, design: .rounded)).monospacedDigit()
                    } else {
                        Text("Đã chạy · xuất phát \(Fmt.clock(s))").font(.caption).foregroundStyle(.secondary)
                        Text(Fmt.duration(ctx.date.timeIntervalSince(s))).font(.system(size: 48, weight: .bold, design: .rounded)).monospacedDigit()
                    }
                } else {
                    Text("Giờ mốc COT \(Fmt.dayClock(config.scheduledStart))").font(.caption).foregroundStyle(.secondary)
                    Text(Fmt.clock(ctx.date)).font(.system(size: 48, weight: .bold, design: .rounded)).monospacedDigit()
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var offRouteBanner: some View {
        Label("Lệch tuyến \(Int(engine.position?.offset ?? 0)) m. Xem bản đồ!", systemImage: "exclamationmark.triangle.fill")
            .font(.headline)
            .frame(maxWidth: .infinity)
            .padding(12)
            .background(.orange, in: RoundedRectangle(cornerRadius: 12))
            .foregroundStyle(.black)
    }

    private func progressCard(route: Route, config: RaceConfig) -> some View {
        let p = engine.position ?? route.position(atIndex: 0)
        let a = engine.assessment
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(Fmt.km(p.distance)).font(.title.bold()).monospacedDigit()
                Text("/ \(Fmt.km(route.totalDistance))").foregroundStyle(.secondary)
                Spacer()
                Text("D+ \(Int(route.gain(at: p)))/\(Int(route.totalGain)) m").font(.subheadline).foregroundStyle(.secondary)
            }
            ProgressView(value: p.distance, total: max(route.totalDistance, 1)).tint(.orange)
            HStack {
                stat(a.refName.isEmpty ? "Pace" : "Pace từ \(a.refName)", Fmt.pace(a.paceFlat))
                Spacer()
                stat("Dự kiến về đích", Fmt.clock(a.finishETA))
            }
        }
        .padding(14)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
    }

    private var gpsRow: some View {
        HStack {
            Image(systemName: engine.progress.tracking ? "location.fill" : "location.slash")
                .foregroundStyle(engine.progress.tracking ? .green : .secondary)
            if let f = engine.lastFix, engine.progress.tracking {
                Text("GPS ±\(Int(f.horizontalAccuracy)) m · \(Fmt.clock(f.timestamp))")
            } else {
                Text(engine.progress.tracking ? "Đang chờ GPS…" : "GPS tắt")
            }
            Spacer()
            if engine.settings.eco { Text("Eco").font(.caption.bold()).padding(4).background(.green.opacity(0.3), in: Capsule()) }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }

    @ViewBuilder private var trackingButton: some View {
        if engine.progress.tracking {
            Button(role: .destructive) { engine.stopTracking() } label: {
                Label("Dừng theo dõi GPS", systemImage: "stop.fill").frame(maxWidth: .infinity).padding(.vertical, 6)
            }
            .buttonStyle(.bordered)
        } else {
            Button { engine.startTracking() } label: {
                Label(engine.progress.actualStart == nil ? "Xuất phát · bật GPS" : "Bật GPS theo dõi", systemImage: "play.fill")
                    .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 8)
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
            if engine.progress.actualStart == nil {
                Text("Bấm khi xuất phát: giờ xuất phát = lúc bấm (sửa được ở tab Tuyến).")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func stat(_ t: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(t).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Text(v).font(.title3.bold()).monospacedDigit()
        }
    }
}

/// Thẻ COT: kịp hay không, dự kiến tới, cần pace bao nhiêu.
struct CotCard: View {
    let a: Assessment
    let config: RaceConfig

    var color: Color {
        switch a.level {
        case .ok: return .green
        case .warn: return .yellow
        case .danger, .missed: return .red
        case .finished: return .blue
        default: return .gray
        }
    }

    var title: String {
        switch a.level {
        case .notStarted: return "Chưa xuất phát"
        case .gathering: return "Đang lấy dữ liệu pace…"
        case .ok: return "Kịp COT"
        case .warn: return "Sát COT — đừng nghỉ lâu"
        case .danger: return "Chậm — dự kiến trễ COT"
        case .missed: return "Đã quá COT"
        case .finished: return "Đã về đích 🎉"
        case .noCutoff: return "Không còn COT phía trước"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Circle().fill(color).frame(width: 12, height: 12)
                Text(title).font(.headline)
                Spacer()
                if let m = a.margin, a.level != .missed {
                    Text(Fmt.margin(m)).font(.headline.monospacedDigit()).foregroundStyle(color)
                }
            }
            if let cp = a.target, let cot = a.targetCutoff {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("COT \(cp.name)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        Text(Fmt.clock(cot)).font(.title.bold()).monospacedDigit()
                        TimelineView(.periodic(from: .now, by: 30)) { ctx in
                            let left = cot.timeIntervalSince(ctx.date)
                            Text(left >= 0 ? "còn \(Fmt.duration(left, seconds: false))" : "đã qua \(Fmt.duration(left, seconds: false))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("Dự kiến tới").font(.caption).foregroundStyle(.secondary)
                        Text(Fmt.clock(a.targetETA)).font(.title.bold()).monospacedDigit().foregroundStyle(color)
                        Text("còn \(Fmt.km(a.metersToTarget))").font(.caption).foregroundStyle(.secondary)
                    }
                }
                HStack {
                    Text("Pace đoạn này").foregroundStyle(.secondary)
                    Text(Fmt.pace(a.paceFlat)).bold().monospacedDigit()
                    Spacer()
                    Text("Cần ≤").foregroundStyle(.secondary)
                    Text(Fmt.pace(a.requiredPaceFlat)).bold().monospacedDigit()
                }
                .font(.subheadline)
                if a.level != .gathering {
                    Text("Dự báo theo pace từ \(a.refName), đã tính dốc (km + D+/100).")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .padding(14)
        .background(color.opacity(0.15), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(color.opacity(0.6), lineWidth: 1))
    }
}

/// Trạm kế tiếp: còn bao xa, lên/xuống bao nhiêu, dự kiến tới lúc nào.
struct NextStationCard: View {
    @EnvironmentObject var engine: RaceEngine
    let route: Route
    let config: RaceConfig

    var body: some View {
        let p = engine.position ?? route.position(atIndex: 0)
        let next = config.checkpoints.first { $0.distance > p.distance + 20 && engine.progress.arrivals[$0.id] == nil }
        VStack(alignment: .leading, spacing: 6) {
            Text("Trạm kế tiếp").font(.caption).foregroundStyle(.secondary)
            if let n = next {
                let np = route.position(atDistance: n.distance)
                HStack {
                    Text(n.kind.badge).font(.caption.bold()).padding(.horizontal, 6).padding(.vertical, 2)
                        .background(n.kind == .water ? Color.blue : Color.red, in: RoundedRectangle(cornerRadius: 4))
                    Text(n.name).font(.headline).lineLimit(1)
                    Spacer()
                    Text(Fmt.clock(engine.assessment.etas[n.id])).font(.headline.monospacedDigit())
                }
                HStack(spacing: 14) {
                    Label(Fmt.km(n.distance - p.distance), systemImage: "arrow.forward")
                    Label("\(Int(route.gain(at: np) - route.gain(at: p))) m", systemImage: "arrow.up.right")
                    Label("\(Int(route.loss(at: np) - route.loss(at: p))) m", systemImage: "arrow.down.right")
                    if let cot = config.cutoffDate(n) { Label(Fmt.clock(cot), systemImage: "clock.badge.exclamationmark") }
                }
                .font(.subheadline).foregroundStyle(.secondary)
            } else {
                Text("Không còn trạm nào phía trước").foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
    }
}

/// Biểu đồ độ cao, đánh dấu checkpoint và vị trí hiện tại.
struct ProfileChart: View {
    let route: Route
    let config: RaceConfig
    let position: Route.Position?

    struct Sample: Identifiable { let id: Int; let km: Double; let ele: Double }

    var samples: [Sample] {
        let n = route.count
        let step = max(1, n / 300)
        return stride(from: 0, to: n, by: step).map { Sample(id: $0, km: route.cumDist[$0] / 1000, ele: route.eles[$0]) }
    }

    var body: some View {
        let s = samples
        let lo = (s.map(\.ele).min() ?? 0) - 20
        Chart {
            ForEach(s) { p in
                AreaMark(x: .value("km", p.km), yStart: .value("m", lo), yEnd: .value("m", p.ele))
                    .foregroundStyle(.orange.opacity(0.25))
                LineMark(x: .value("km", p.km), y: .value("m", p.ele)).foregroundStyle(.orange)
            }
            ForEach(config.checkpoints) { cp in
                RuleMark(x: .value("km", cp.distance / 1000))
                    .foregroundStyle(config.cutoffDate(cp) != nil ? .red.opacity(0.7) : .white.opacity(0.25))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
            if let p = position {
                PointMark(x: .value("km", p.distance / 1000), y: .value("m", route.elevation(at: p)))
                    .foregroundStyle(.white).symbolSize(80)
            }
        }
        .chartYScale(domain: lo...((s.map(\.ele).max() ?? 0) + 20))
        .chartXAxis { AxisMarks(values: .automatic(desiredCount: 6)) }
    }
}
