import CoreLocation
import SwiftUI

struct DriveView: View {
    @EnvironmentObject private var drive: DriveMode

    var body: some View { DriveForm(location: drive.location) }
}

private struct DriveForm: View {
    @EnvironmentObject private var drive: DriveMode
    @ObservedObject var location: LocationKeeper
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button(drive.phase == .off ? "Start Drive Mode" : "Stop Drive Mode", role: drive.phase == .off ? nil : .destructive) {
                        Task {
                            error = nil
                            if drive.phase != .off { return await drive.stop() }
                            do { try await drive.start() } catch { self.error = error.localizedDescription }
                        }
                    }
                    LabeledContent("Status", value: status).accessibilityIdentifier("drive-status")
                    if let message = error ?? drive.note { Text(message).foregroundStyle(.red) }
                } footer: {
                    Text("While Drive Mode is on, a card on your CarPlay screen shows who's at the door. It stops by itself after 8 hours.")
                }
                if drive.phase != .off {
                    Section {
                        Button("Send a test alert in 10 seconds") { drive.testAlert(after: 10) }
                    } footer: { Text("Lock the phone or look at the car screen after tapping.") }
                }
                Section {
                    LabeledContent("Location", value: locationText)
                    if location.status == .authorizedWhenInUse { Button("Allow automatic start") { location.askForAlways() } }
                } footer: {
                    Text("iOS only lets this app keep running in your pocket if it uses location. CamGlance never stores or sends where you are. Choose Always if you want Drive Mode to start by itself.")
                }
                Section("Start when CarPlay connects") {
                    Text("1. Open the Shortcuts app, then Automation, and add one.")
                    Text("2. Choose CarPlay, Connects, and Run Immediately.")
                    Text("3. Add the CamGlance action Start Drive Mode.")
                    Text("4. Make another for Disconnects with Stop Drive Mode.")
                }
            }
            .navigationTitle("Drive")
        }
    }

    private var status: String {
        switch drive.phase {
        case .off: return "Off"
        case .starting: return "Connecting…"
        case .watching: return "Watching"
        case .reconnecting: return "Reconnecting…"
        }
    }

    private var locationText: String {
        switch location.status {
        case .authorizedAlways: return "Always"
        case .authorizedWhenInUse: return "While using"
        case .notDetermined: return "Not asked yet"
        default: return "Off. Alerts stop when the phone locks."
        }
    }
}
