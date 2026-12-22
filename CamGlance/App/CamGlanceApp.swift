import SwiftUI
import WidgetKit

@main
struct CamGlanceApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .environmentObject(DriveMode.shared)
                .task { if DriveMode.shared.phase == .off { await DriveMode.shared.endLeftovers() } }
        }
    }
}

@MainActor
final class AppModel: ObservableObject {
    enum Tab: Hashable { case cameras, events, drive, settings }

    @Published private(set) var settings = SharedStore.loadSettings()
    @Published var tab = Tab.cameras
    @Published var openCamera: CameraSetup?

    func save(_ new: AppSettings) throws {
        try SharedStore.save(new)
        settings = new
        WidgetCenter.shared.reloadAllTimelines()
    }

    func signOut() async {
        await DriveMode.shared.stop()
        try? SharedStore.save(nil)
        settings = nil
        tab = .cameras
        WidgetCenter.shared.reloadAllTimelines()
    }

    func open(_ url: URL) {
        guard url.scheme == "camglance" else { return }
        if url.host == "events" { tab = .events }
        if url.host == "camera" {
            tab = .cameras
            openCamera = settings?.cameras.first { $0.entityID == url.lastPathComponent }
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        if let settings = model.settings {
            TabView(selection: $model.tab) {
                CamerasView(settings: settings).tabItem { Label("Cameras", systemImage: "video") }.tag(AppModel.Tab.cameras)
                EventsView(settings: settings).tabItem { Label("Events", systemImage: "clock") }.tag(AppModel.Tab.events)
                DriveView().tabItem { Label("Drive", systemImage: "car") }.tag(AppModel.Tab.drive)
                SettingsView(settings: settings).tabItem { Label("Settings", systemImage: "gearshape") }.tag(AppModel.Tab.settings)
            }
            .onOpenURL(perform: model.open)
        } else {
            SetupView()
        }
    }
}
