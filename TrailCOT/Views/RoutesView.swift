import SwiftUI
import UniformTypeIdentifiers

struct RoutesView: View {
    @EnvironmentObject var engine: RaceEngine
    @StateObject private var downloader = TileDownloader()
    @State private var importing = false
    @State private var tileInfo: (missing: Int, total: Int)?
    @State private var cacheMB: Double = 0
    @State private var confirmReset = false
    @State private var confirmTest = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Tuyến") {
                    ForEach(engine.routes) { r in
                        Button { engine.select(r.id) } label: {
                            HStack {
                                Image(systemName: r.id == engine.config?.id ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(r.id == engine.config?.id ? .orange : .secondary)
                                VStack(alignment: .leading) {
                                    Text(r.name).foregroundStyle(.primary)
                                    Text("\(r.checkpoints.count) điểm · mốc \(Fmt.dayClock(r.scheduledStart))")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .onDelete { idx in idx.map { engine.routes[$0].id }.forEach(engine.deleteRoute) }
                    Button { importing = true } label: { Label("Import file GPX…", systemImage: "square.and.arrow.down") }
                }

                if let config = engine.config, let route = engine.route {
                    Section {
                        LabeledContent("Quãng đường", value: Fmt.km(route.totalDistance))
                        LabeledContent("D+ / D-", value: "\(Int(route.totalGain)) / \(Int(route.totalLoss)) m")
                        if !route.hasElevation {
                            Text("GPX không có độ cao: dự báo chỉ dựa trên quãng đường.").font(.caption).foregroundStyle(.orange)
                        }
                        DatePicker("Giờ mốc COT", selection: Binding(
                            get: { config.scheduledStart },
                            set: { d in engine.updateConfig { $0.scheduledStart = d } }),
                                   displayedComponents: [.date, .hourAndMinute])
                        if let s = engine.progress.actualStart {
                            DatePicker("Bạn xuất phát lúc", selection: Binding(get: { s }, set: { engine.setActualStart($0) }),
                                       displayedComponents: [.date, .hourAndMinute])
                        } else {
                            Button("Đặt giờ xuất phát = giờ mốc") { engine.setActualStart(config.scheduledStart) }
                        }
                    } header: { Text("Cuộc chạy") } footer: {
                        Text("Giờ mốc COT: giờ BTC dùng để tính COT (đổi giờ mốc thì mọi COT dời theo). Giờ xuất phát của bạn chỉ dùng tính thời gian đã chạy và pace.")
                    }

                    Section {
                        if downloader.running {
                            ProgressView(value: Double(downloader.done), total: Double(max(downloader.total, 1))) {
                                Text("Đang tải \(downloader.done)/\(downloader.total) tile")
                            }
                            Button("Dừng tải", role: .destructive) { downloader.cancel() }
                        } else {
                            Button {
                                downloader.start(route: route)
                            } label: {
                                Label(tileInfo.map { $0.missing == 0 ? "Đã đủ bản đồ offline (\($0.total) tile)" : "Tải bản đồ offline (\($0.missing)/\($0.total) tile, ~\($0.missing * 20 / 1000 + 1) MB)" } ?? "Tải bản đồ offline",
                                      systemImage: "arrow.down.circle")
                            }
                            .disabled(tileInfo?.missing == 0)
                        }
                        if let m = downloader.message { Text(m).font(.caption).foregroundStyle(.secondary) }
                        Toggle("Tự tải tile thiếu khi có mạng", isOn: $engine.settings.useOnlineBaseMap)
                        LabeledContent("Bộ nhớ bản đồ", value: String(format: "%.1f MB", cacheMB))
                    } header: { Text("Bản đồ offline") } footer: {
                        Text("Tải trước khi đi (cần Wi-Fi/4G). Bản đồ địa hình OpenTopoMap, zoom 10–17 dọc hành lang tuyến. Trong rừng không có mạng vẫn xem được vị trí GPS.")
                    }
                }

                Section {
                    Stepper("Nhắc mỗi \(engine.settings.alertIntervalMin) phút khi chậm", value: $engine.settings.alertIntervalMin, in: 1...30)
                    Stepper("Báo \"sát COT\" khi sớm < \(engine.settings.warnBufferMin) phút", value: $engine.settings.warnBufferMin, in: 0...120, step: 5)
                    Stepper("Lệch tuyến > \(engine.settings.offRouteMeters) m", value: $engine.settings.offRouteMeters, in: 30...300, step: 10)
                    Toggle("Đọc to cảnh báo (tai nghe)", isOn: $engine.settings.voice)
                    Button("Nghe thử giọng đọc") { engine.alerts.say("Thử giọng đọc. Bạn đang sớm hơn COT hai mươi phút.") }
                } header: { Text("Cảnh báo") }

                Section {
                    Toggle("Chế độ tiết kiệm pin (Eco)", isOn: $engine.settings.eco)
                } header: { Text("Pin") } footer: {
                    Text("Eco: GPS cập nhật thưa (~40 m) và độ chính xác thấp hơn, đổi lại tốn ít pin hơn; dùng khi pin yếu hoặc đoạn đường rõ. Luôn: khoá màn hình khi không xem, độ sáng thấp, giao diện tối. App không dùng mạng khi chạy.")
                }

                if engine.config != nil {
                    Section {
                        Button("Chạy thử ngay (dời giờ mốc về bây giờ)") { confirmTest = true }
                        Button("Xoá tiến độ (giờ xuất phát, giờ tới CP)", role: .destructive) { confirmReset = true }
                    } header: { Text("Khác") }
                }
            }
            .navigationTitle("Tuyến & cài đặt")
            .fileImporter(isPresented: $importing, allowedContentTypes: gpxTypes) { r in
                if case .success(let url) = r { engine.importGPX(url) }
            }
            .confirmationDialog("Dời giờ mốc COT về bây giờ và bắt đầu chạy thử? COT dời theo.", isPresented: $confirmTest, titleVisibility: .visible) {
                Button("Chạy thử") { engine.startTestRunNow() }
            }
            .confirmationDialog("Xoá giờ xuất phát và mọi giờ tới checkpoint?", isPresented: $confirmReset, titleVisibility: .visible) {
                Button("Xoá", role: .destructive) { engine.resetProgress() }
            }
            .task(id: engine.config?.id) {
                refreshTiles()
                #if DEBUG
                if ProcessInfo.processInfo.environment["TRAILCOT_DOWNLOAD"] != nil, let r = engine.route { downloader.start(route: r) }
                #endif
            }
            .onChange(of: downloader.running) { _, r in if !r { refreshTiles() } }
        }
    }

    private var gpxTypes: [UTType] {
        [UTType(filenameExtension: "gpx"), UTType(importedAs: "com.topografix.gpx"), .xml].compactMap { $0 }
    }

    private func refreshTiles() {
        guard let route = engine.route else { tileInfo = nil; return }
        Task.detached(priority: .utility) {
            let all = TileStore.tiles(for: route)
            let miss = all.filter { !TileStore.shared.has(z: $0.z, x: $0.x, y: $0.y) }.count
            let mb = Double(TileStore.shared.diskBytes) / 1_000_000
            await MainActor.run {
                tileInfo = (miss, all.count)
                cacheMB = mb
            }
        }
    }
}
