import SwiftUI

struct CheckpointsView: View {
    @EnvironmentObject var engine: RaceEngine
    @State private var editing: Checkpoint?
    @State private var adding = false

    var body: some View {
        NavigationStack {
            Group {
                if let config = engine.config, let route = engine.route {
                    List {
                        Section {
                            ForEach(Array(config.checkpoints.enumerated()), id: \.element.id) { i, cp in
                                row(cp, prev: i > 0 ? config.checkpoints[i - 1] : nil, config: config, route: route)
                                    .contentShape(Rectangle())
                                    .onTapGesture { editing = cp }
                                    .swipeActions(edge: .leading) {
                                        if cp.kind != .start {
                                            if engine.progress.arrivals[cp.id] == nil {
                                                Button("Tới rồi") { engine.markArrived(cp) }.tint(.green)
                                            } else {
                                                Button("Xoá giờ") { engine.clearArrival(cp) }.tint(.gray)
                                            }
                                        }
                                    }
                            }
                        } footer: {
                            Text("Chạm để sửa tên, km, COT. Vuốt phải để ghi/xoá giờ tới. Giờ tới được ghi tự động khi GPS đi qua.")
                        }
                    }
                    .toolbar {
                        Button { adding = true } label: { Image(systemName: "plus") }
                    }
                    .sheet(item: $editing) { cp in
                        CheckpointEditor(cp: cp, config: config, route: route, isNew: false)
                    }
                    .sheet(isPresented: $adding) {
                        CheckpointEditor(cp: Checkpoint(name: "Checkpoint", kind: .checkpoint,
                                                        distance: engine.position?.distance ?? route.totalDistance / 2),
                                         config: config, route: route, isNew: true)
                    }
                } else {
                    ContentUnavailableView("Chưa có tuyến", systemImage: "flag.checkered")
                }
            }
            .navigationTitle("Checkpoint & COT")
        }
    }

    private func row(_ cp: Checkpoint, prev: Checkpoint?, config: RaceConfig, route: Route) -> some View {
        let arrived = engine.progress.arrivals[cp.id]
        let cot = config.cutoffDate(cp)
        let eta = engine.assessment.etas[cp.id]
        let p0 = route.position(atDistance: prev?.distance ?? 0), p1 = route.position(atDistance: cp.distance)
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(cp.kind.badge).font(.caption2.bold()).padding(.horizontal, 5).padding(.vertical, 2)
                    .background(badgeColor(cp), in: RoundedRectangle(cornerRadius: 4))
                Text(cp.name).font(.headline).lineLimit(1)
                Spacer()
                if let cot { Text("COT \(Fmt.clock(cot))").font(.subheadline.bold()).foregroundStyle(.red) }
            }
            HStack(spacing: 10) {
                Text("km \(String(format: "%.1f", cp.distance / 1000))")
                if prev != nil {
                    Text("+\(String(format: "%.1f", (cp.distance - (prev?.distance ?? 0)) / 1000)) km")
                    Text("↑\(Int(route.gain(at: p1) - route.gain(at: p0))) ↓\(Int(route.loss(at: p1) - route.loss(at: p0)))")
                }
                Spacer()
                if let arrived {
                    Text("tới \(Fmt.clock(arrived))").foregroundStyle(.green)
                    if let cot { Text(Fmt.margin(cot.timeIntervalSince(arrived))).foregroundStyle(cot >= arrived ? .green : .red) }
                } else if let eta {
                    Text("dự kiến \(Fmt.clock(eta))")
                        .foregroundStyle(cot.map { eta > $0 ? Color.red : .primary } ?? .secondary)
                }
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    private func badgeColor(_ cp: Checkpoint) -> Color {
        switch cp.kind {
        case .water: return .blue
        case .start, .finish: return .purple
        default: return .red
        }
    }
}

struct CheckpointEditor: View {
    @EnvironmentObject var engine: RaceEngine
    @Environment(\.dismiss) private var dismiss
    @State var cp: Checkpoint
    let config: RaceConfig
    let route: Route
    let isNew: Bool
    @State private var hasCutoff = false
    @State private var cutoff = Date()
    @State private var kmText = ""
    @State private var arrival: Date?

    var body: some View {
        NavigationStack {
            Form {
                Section("Checkpoint") {
                    TextField("Tên", text: $cp.name)
                    Picker("Loại", selection: $cp.kind) {
                        ForEach(Checkpoint.Kind.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    HStack {
                        Text("Km trên tuyến")
                        TextField("km", text: $kmText).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    }
                }
                Section {
                    Toggle("Có COT", isOn: $hasCutoff)
                    if hasCutoff {
                        DatePicker("COT", selection: $cutoff, displayedComponents: [.date, .hourAndMinute])
                    }
                } header: { Text("Cut-off time") } footer: {
                    Text("COT lưu theo khoảng cách tới giờ mốc (\(Fmt.dayClock(config.scheduledStart))), nên khi chạy thử dời giờ mốc thì COT dời theo.")
                }
                if cp.kind != .start {
                    Section("Giờ tới thực tế") {
                        if let a = arrival {
                            DatePicker("Tới lúc", selection: Binding(get: { a }, set: { arrival = $0 }),
                                       displayedComponents: [.date, .hourAndMinute])
                            Button("Xoá giờ tới", role: .destructive) { arrival = nil }
                        } else {
                            Button("Đánh dấu đã tới bây giờ") { arrival = Date() }
                        }
                    }
                }
                if !isNew, cp.kind != .start, cp.kind != .finish {
                    Section {
                        Button("Xoá checkpoint", role: .destructive) {
                            engine.updateConfig { $0.checkpoints.removeAll { $0.id == cp.id } }
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(isNew ? "Thêm checkpoint" : cp.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Huỷ") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Lưu") { save() } }
            }
            .onAppear {
                kmText = String(format: "%.2f", cp.distance / 1000)
                hasCutoff = cp.cutoffOffset != nil
                cutoff = config.cutoffDate(cp) ?? config.scheduledStart.addingTimeInterval(3600)
                arrival = engine.progress.arrivals[cp.id]
            }
        }
    }

    private func save() {
        if let km = Double(kmText.replacingOccurrences(of: ",", with: ".")) {
            cp.distance = max(0, min(route.totalDistance, km * 1000))
        }
        cp.cutoffOffset = hasCutoff ? cutoff.timeIntervalSince(config.scheduledStart) : nil
        let item = cp
        engine.updateConfig { c in
            if let i = c.checkpoints.firstIndex(where: { $0.id == item.id }) { c.checkpoints[i] = item }
            else { c.checkpoints.append(item) }
        }
        if let arrival { engine.markArrived(item, at: arrival) }
        else if engine.progress.arrivals[item.id] != nil { engine.clearArrival(item) }
        dismiss()
    }
}
