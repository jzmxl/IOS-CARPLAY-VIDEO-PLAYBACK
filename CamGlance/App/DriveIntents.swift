import AppIntents

/// Actions for the Shortcuts app, so Drive Mode can start when CarPlay connects.
struct StartDriveModeIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Start Drive Mode"
    static var description = IntentDescription("Shows doorbell and camera alerts on the CarPlay screen.")

    @MainActor func perform() async throws -> some IntentResult {
        try await DriveMode.shared.start()
        return .result()
    }
}

struct StopDriveModeIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Stop Drive Mode"
    static var description = IntentDescription("Stops the doorbell and camera alerts.")

    @MainActor func perform() async throws -> some IntentResult {
        await DriveMode.shared.stop()
        return .result()
    }
}

struct CamGlanceShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartDriveModeIntent(), phrases: ["Start \(.applicationName) Drive Mode"],
                    shortTitle: "Start Drive Mode", systemImageName: "car.fill")
        AppShortcut(intent: StopDriveModeIntent(), phrases: ["Stop \(.applicationName) Drive Mode"],
                    shortTitle: "Stop Drive Mode", systemImageName: "stop.circle")
    }
}
