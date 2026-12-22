import SwiftUI

struct SetupView: View {
    @State private var address = ""
    @State private var token = ""
    @State private var error: String?
    @State private var isBusy = false
    @State private var found: Found?

    struct Found: Hashable {
        var server: ServerConfig
        var states: [HAState]
        static func == (a: Found, b: Found) -> Bool { a.server == b.server }
        func hash(into h: inout Hasher) { h.combine(server.baseURL) }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://ha.example.com", text: $address)
                        .keyboardType(.URL).textContentType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .accessibilityIdentifier("address")
                } header: { Text("Home Assistant address") } footer: {
                    Text("Use the address that works when you're away from home, or the car won't be able to reach it.")
                }
                Section {
                    // Not a SecureField: iOS would offer to copy the token into Passwords.
                    TextField("Paste your token", text: $token)
                        .keyboardType(.asciiCapable).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .accessibilityIdentifier("token")
                } header: { Text("Access token") } footer: {
                    Text("In Home Assistant, tap your name, then Security, then Long-lived access tokens, then Create token. It stays on this iPhone.")
                }
                Section {
                    Button(action: connect) {
                        HStack {
                            Text("Connect")
                            if isBusy { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(isBusy || address.isEmpty || token.isEmpty)
                    if let error { Text(error).foregroundStyle(.red).accessibilityIdentifier("error") }
                }
            }
            .navigationTitle("CamGlance")
            .navigationDestination(item: $found) { CameraPicker(server: $0.server, states: $0.states, current: []) }
        }
    }

    private func connect() {
        error = nil
        isBusy = true
        Task {
            defer { isBusy = false }
            do {
                let server = ServerConfig(baseURL: try ServerAddress.normalise(address),
                                          token: token.trimmingCharacters(in: .whitespacesAndNewlines))
                found = Found(server: server, states: try await HAClient(server: server).states())
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct CameraPicker: View {
    let server: ServerConfig
    let states: [HAState]
    let current: [CameraSetup]
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var candidates: [CameraCandidate] = []
    @State private var chosen: Set<String> = []
    @State private var error: String?

    var body: some View {
        List {
            Section {
                ForEach(candidates) { c in
                    Toggle(isOn: Binding(get: { chosen.contains(c.id) }, set: { on in
                        if on { chosen.insert(c.id) } else { chosen.remove(c.id) }
                    })) {
                        VStack(alignment: .leading) {
                            Text(c.camera.name)
                            Text(detail(c)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityIdentifier(c.id)
                }
            } footer: {
                Text(candidates.isEmpty ? "Home Assistant has no cameras this token can see."
                     : "The first camera you choose is the one new widgets show.")
            }
            if let error { Text(error).foregroundStyle(.red) }
        }
        .navigationTitle("Choose cameras")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(chosen.isEmpty) }
        }
        .onAppear {
            guard candidates.isEmpty else { return }
            candidates = CameraCatalog.discover(states)
            chosen = current.isEmpty ? Set(candidates.filter(\.suggested).map(\.id)) : Set(current.map(\.entityID))
        }
    }

    private func detail(_ c: CameraCandidate) -> String {
        if !c.isAvailable { return "Offline" }
        let alert = c.camera.alertSensors.contains(where: CameraCatalog.isBell) ? "Doorbell alerts"
            : c.camera.alertSensors.isEmpty ? "No alerts found" : "Person alerts"
        return c.camera.canStream ? alert : "\(alert) · pictures only"
    }

    private func save() {
        // Cameras that are already set up keep their order, name and alert choices.
        let kept = current.filter { chosen.contains($0.entityID) }
        let added = candidates.map(\.camera).filter { c in chosen.contains(c.entityID) && !kept.contains { $0.entityID == c.entityID } }
        do {
            try model.save(AppSettings(server: server, cameras: kept + added))
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}
