import SwiftUI

struct SettingsView: View {
    let settings: AppSettings
    @EnvironmentObject private var model: AppModel
    @State private var states: [HAState]?
    @State private var error: String?
    @State private var copied = false
    @State private var confirmSignOut = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(settings.cameras) { cam in
                        NavigationLink(cam.name) { CameraEditor(settings: settings, camera: cam, sensors: sensors) }
                    }
                    .onMove { from, to in
                        var s = settings
                        s.cameras.move(fromOffsets: from, toOffset: to)
                        save(s)
                    }
                    if let states {
                        NavigationLink("Add or remove cameras") { CameraPicker(server: settings.server, states: states, current: settings.cameras) }
                    }
                } header: { HStack { Text("Cameras"); Spacer(); EditButton().font(.caption) } } footer: {
                    Text(error ?? "The first camera is the one new widgets show.")
                }
                Section {
                    LabeledContent("Shares with widgets", value: AppGroup.isShared ? "Yes" : "No, use the setup code")
                    Button(copied ? "Copied" : "Copy setup code") {
                        UIPasteboard.general.setItems([["public.utf8-plain-text": SetupCode.make(settings)]],
                                                      options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(300)])
                        copied = true
                    }
                } header: { Text("Widgets") } footer: {
                    Text("If a widget says to open CamGlance, touch and hold it, choose Edit Widget, and paste the setup code. The code contains your access token, so don't send it to anyone.")
                }
                Section {
                    LabeledContent("Server", value: settings.server.baseURL.host ?? "")
                    LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                    Button("Disconnect", role: .destructive) { confirmSignOut = true }
                }
            }
            .navigationTitle("Settings")
            .confirmationDialog("Remove your server, token and cameras from this iPhone?", isPresented: $confirmSignOut, titleVisibility: .visible) {
                Button("Disconnect", role: .destructive) { Task { await model.signOut() } }
            }
            .task {
                do { states = try await HAClient(server: settings.server).states() } catch { self.error = error.localizedDescription }
            }
        }
    }

    private var sensors: [HAState] { (states ?? []).filter { $0.entityID.hasPrefix("binary_sensor.") } }

    private func save(_ s: AppSettings) {
        do { try model.save(s) } catch { self.error = error.localizedDescription }
    }
}

struct CameraEditor: View {
    let settings: AppSettings
    @State var camera: CameraSetup
    let sensors: [HAState]
    @EnvironmentObject private var model: AppModel
    @State private var search = ""
    @State private var error: String?

    private var shown: [HAState] {
        let text = search.lowercased()
        return sensors
            .filter { text.isEmpty || $0.name.lowercased().contains(text) || $0.entityID.contains(text) }
            .sorted { (camera.alertSensors.contains($0.entityID) ? 0 : 1, $0.name.lowercased()) < (camera.alertSensors.contains($1.entityID) ? 0 : 1, $1.name.lowercased()) }
    }

    var body: some View {
        List {
            Section("Name") { TextField("Name", text: $camera.name) }
            Section {
                ForEach(shown, id: \.entityID) { s in
                    Button {
                        if let i = camera.alertSensors.firstIndex(of: s.entityID) { camera.alertSensors.remove(at: i) }
                        else { camera.alertSensors.append(s.entityID) }
                    } label: {
                        HStack {
                            Text(s.name).foregroundStyle(.primary)
                            Spacer()
                            if camera.alertSensors.contains(s.entityID) { Image(systemName: "checkmark").foregroundStyle(.tint) }
                        }
                    }
                }
            } header: { Text("Alert me when these turn on") } footer: { if let error { Text(error).foregroundStyle(.red) } }
        }
        .searchable(text: $search, prompt: "Find a sensor")
        .navigationTitle(camera.name)
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear(perform: save)
    }

    private func save() {
        guard var s = model.settings, let i = s.cameras.firstIndex(where: { $0.entityID == camera.entityID }), s.cameras[i] != camera else { return }
        if camera.name.trimmingCharacters(in: .whitespaces).isEmpty { camera.name = s.cameras[i].name }
        s.cameras[i] = camera
        do { try model.save(s) } catch { self.error = error.localizedDescription }
    }
}
