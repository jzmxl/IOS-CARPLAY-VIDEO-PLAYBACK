import ActivityKit
import Foundation
import WidgetKit

enum DriveError: LocalizedError {
    case notSetUp, noSensors, activitiesOff

    var errorDescription: String? {
        switch self {
        case .notSetUp: return "Open CamGlance and connect to Home Assistant first."
        case .noSensors: return "Choose an alert sensor for at least one camera in Settings."
        case .activitiesOff: return "Turn on Live Activities for CamGlance in the iPhone's Settings app."
        }
    }
}

/// Watches the alert sensors and shows them as a Live Activity, which iOS puts on the CarPlay screen.
@MainActor
final class DriveMode: ObservableObject {
    static let shared = DriveMode()

    enum Phase { case off, starting, watching, reconnecting }
    @Published private(set) var phase: Phase = .off
    @Published private(set) var note: String?
    let location = LocationKeeper()

    /// iOS ends a Live Activity after eight hours, so Drive Mode stops then too.
    private let longestDrive: TimeInterval = 8 * 3600
    private var activity: Activity<DriveAttributes>?
    private var tasks: [Task<Void, Never>] = []
    private var calmDown: Task<Void, Never>?
    private var state = DriveMode.idleState
    /// Set while a ring may have been missed: when Home Assistant was last heard from.
    private var lostConnectionAt: Date?
    private var bellsShown: [String: Date] = [:]

    private static let idleState = DriveAttributes.ContentState(title: "Watching", cameraName: "", eventDate: nil, imageFile: nil,
                                                                tinyImage: nil, isAlert: false, isConnected: true)

    func start() async throws {
        guard phase == .off else { return }
        guard let settings = SharedStore.loadSettings(), !settings.cameras.isEmpty else { throw DriveError.notSetUp }
        let sensors = Array(Set(settings.cameras.flatMap(\.alertSensors))).sorted()
        guard !sensors.isEmpty else { throw DriveError.noSensors }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { throw DriveError.activitiesOff }
        phase = .starting
        note = nil
        lostConnectionAt = nil
        bellsShown = [:]
        await endLeftovers()
        state = Self.idleState
        state.cameraName = settings.cameras.filter { !$0.alertSensors.isEmpty }.map(\.name).joined(separator: ", ")
        do {
            activity = try Activity.request(attributes: DriveAttributes(), content: .init(state: state, staleDate: nil))
        } catch {
            phase = .off
            throw error
        }
        location.start()
        tasks = [
            Task { await self.watch(settings, sensors: sensors) },
            Task { [activity] in
                guard let updates = activity?.activityStateUpdates else { return }
                for await s in updates where s == .dismissed || s == .ended { await self.stop(); return }
            },
            Task {
                try? await Task.sleep(nanoseconds: UInt64(self.longestDrive * 1_000_000_000))
                if !Task.isCancelled { await self.stop() }
            }
        ]
    }

    func stop(note: String? = nil) async {
        guard phase != .off else { return }
        phase = .off
        self.note = note
        tasks.forEach { $0.cancel() }
        tasks = []
        calmDown?.cancel()
        location.stop()
        let ended = activity
        activity = nil
        await ended?.end(nil, dismissalPolicy: .immediate)
    }

    /// Clears a card left behind if the app was closed during a drive.
    func endLeftovers() async {
        let old = Activity<DriveAttributes>.activities.filter { $0.id != activity?.id }
        for a in old { await a.end(nil, dismissalPolicy: .immediate) }
    }

    func testAlert(after seconds: Double) {
        guard let settings = SharedStore.loadSettings(),
              let cam = settings.cameras.first(where: { !$0.alertSensors.isEmpty }) else { return }
        Task {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            await alert(cam, title: "Test alert", at: Date(), settings: settings)
        }
    }

    // MARK: Watching

    private func watch(_ settings: AppSettings, sensors: [String]) async {
        var gate = AlertGate()
        var delay = 2.0
        while !Task.isCancelled {
            let socket = HASocket(server: settings.server)
            do {
                try await socket.connect()
                let changes = try await socket.subscribe(entities: sensors)
                phase = .watching
                delay = 2
                let catchUp = Task { await self.catchUp(settings) }
                let ping = Task {
                    while !Task.isCancelled {
                        try? await Task.sleep(nanoseconds: 15_000_000_000)
                        if Task.isCancelled { return }
                        do { _ = try await socket.command("ping", timeout: 8) } catch { return await socket.close() }
                    }
                }
                defer { catchUp.cancel(); ping.cancel() }
                var tracker = EntityTracker()
                for try await event in changes {
                    for change in tracker.apply(event) where gate.shouldAlert(change, now: Date()) {
                        guard let cam = settings.camera(watching: change.entityID) else { continue }
                        let isBell = CameraCatalog.isBell(change.entityID)
                        if isBell { bellsShown[cam.entityID] = Date() }
                        let title = isBell ? "Doorbell rang" : "Someone's there"
                        Task { await self.alert(cam, title: title, at: Date(), settings: settings) }
                    }
                }
            } catch HAError.unauthorised {
                await socket.close()
                return await stop(note: HAError.unauthorised.errorDescription)
            } catch {}
            let lastHeard = await socket.lastHeard
            await socket.close()
            if Task.isCancelled { return }
            if lostConnectionAt == nil { lostConnectionAt = lastHeard ?? Date() }
            phase = .reconnecting
            state.isConnected = false
            await push()
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            delay = min(delay * 2, 30)
        }
    }

    /// After connecting, shows the latest event, and alerts for a ring missed while the connection was down.
    private func catchUp(_ settings: AppSettings) async {
        state.isConnected = true
        await push()
        // The time stays set until the check succeeds, so another drop part-way through can't lose the ring.
        for _ in 0..<3 {
            guard let lostAt = lostConnectionAt else { break }
            if let rings = try? await EventLoader.rings(settings, settings.cameras, hours: 1) {
                if Task.isCancelled { return }
                lostConnectionAt = nil
                if let ring = MissedRing.latest(rings, lastHeard: lostAt, alerted: bellsShown, now: Date()),
                   let cam = settings.cameras.first(where: { $0.entityID == ring.cameraID }) {
                    bellsShown[cam.entityID] = ring.date
                    return await alert(cam, title: ring.title, at: ring.date, settings: settings)
                }
            } else {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                if Task.isCancelled { return }
            }
        }
        guard let last = try? await EventLoader.recent(settings, limit: 1).first, !Task.isCancelled, !state.isAlert,
              last.date > (state.eventDate ?? .distantPast) else { return }
        state.title = "Last: \(last.title)"
        state.cameraName = last.cameraName
        state.eventDate = last.date
        if let path = last.imagePath, let picture = try? await HAClient(server: settings.server).image(path: path, maxPixels: 400) {
            setPicture(picture)
        }
        await push()
    }

    private final class Flag { var isSet = false }

    private func alert(_ cam: CameraSetup, title: String, at date: Date, settings: AppSettings) async {
        guard phase != .off else { return }
        state.title = title
        state.cameraName = cam.name
        state.eventDate = date
        state.isAlert = true
        state.imageFile = nil
        state.tinyImage = nil
        // Wait briefly for a picture. If the camera is slow, alert without it and add it when it arrives.
        let alerted = Flag()
        let early = Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if !Task.isCancelled, !alerted.isSet {
                alerted.isSet = true
                await self.push(sound: true)
            }
        }
        let picture = try? await HAClient(server: settings.server).snapshot(cam, width: 640)
        early.cancel()
        guard state.eventDate == date else { return }
        if let picture { setPicture(picture) }
        let needsSound = !alerted.isSet
        alerted.isSet = true
        await push(sound: needsSound)
        WidgetCenter.shared.reloadAllTimelines()
        calmDown?.cancel()
        calmDown = Task {
            try? await Task.sleep(nanoseconds: 120_000_000_000)
            guard !Task.isCancelled else { return }
            self.state.isAlert = false
            await self.push()
        }
    }

    private func setPicture(_ jpeg: Data) {
        if AppGroup.isShared, let small = ImageTools.jpeg(jpeg, maxPixels: 400) {
            state.imageFile = SharedStore.saveAlertImage(small, at: Date())
            state.tinyImage = nil
        } else {
            state.imageFile = nil
            state.tinyImage = ImageTools.tiny(jpeg)
        }
    }

    private func push(sound: Bool = false) async {
        guard let activity else { return }
        let content = ActivityContent(state: state, staleDate: nil)
        if sound {
            await activity.update(content, alertConfiguration: AlertConfiguration(title: "\(state.title)", body: "\(state.cameraName)", sound: .default))
        } else {
            await activity.update(content)
        }
    }
}
