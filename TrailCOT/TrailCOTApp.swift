import SwiftUI

@main
struct TrailCOTApp: App {
    @StateObject private var engine = RaceEngine()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(engine)
                .preferredColorScheme(.dark) // màn OLED: nền đen đỡ tốn pin
                .onOpenURL { engine.importGPX($0) }
        }
        .onChange(of: phase) { _, p in engine.setForeground(p == .active) }
    }
}

struct RootView: View {
    @EnvironmentObject var engine: RaceEngine
    @State private var tab = Int(ProcessInfo.processInfo.environment["TRAILCOT_TAB"] ?? "") ?? 0

    var body: some View {
        TabView(selection: $tab) {
            DashboardView(goToRoutes: { tab = 3 })
                .tabItem { Label("Chạy", systemImage: "figure.run") }.tag(0)
            MapScreen(visible: tab == 1)
                .tabItem { Label("Bản đồ", systemImage: "map") }.tag(1)
            CheckpointsView()
                .tabItem { Label("Checkpoint", systemImage: "flag.checkered") }.tag(2)
            RoutesView()
                .tabItem { Label("Tuyến", systemImage: "list.bullet") }.tag(3)
        }
        .alert("Lỗi", isPresented: Binding(get: { engine.errorMessage != nil }, set: { if !$0 { engine.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(engine.errorMessage ?? "") }
    }
}
