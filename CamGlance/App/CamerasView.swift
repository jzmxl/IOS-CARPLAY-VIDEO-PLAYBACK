import AVKit
import SwiftUI

struct CamerasView: View {
    let settings: AppSettings
    @EnvironmentObject private var model: AppModel
    @State private var refresh = 0

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 14)], spacing: 14) {
                    ForEach(settings.cameras) { cam in
                        Button { model.openCamera = cam } label: { CameraCell(settings: settings, camera: cam, refresh: refresh) }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("open-\(cam.entityID)")
                    }
                }
                .padding()
            }
            .navigationTitle("Cameras")
            .refreshable { refresh += 1 }
            .navigationDestination(item: $model.openCamera) { LiveView(settings: settings, camera: $0) }
        }
    }
}

struct CameraCell: View {
    let settings: AppSettings
    let camera: CameraSetup
    let refresh: Int
    @State private var image: UIImage?
    @State private var date: Date?
    @State private var message: String?

    var body: some View {
        CameraTile(name: camera.name, image: image, imageDate: date, event: nil, message: message)
            .aspectRatio(16 / 9, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(Rectangle())
            .task(id: refresh) {
                if image == nil, let old = SharedStore.latestImage(camera: camera.entityID) {
                    image = UIImage(data: old.data)
                    date = old.date
                }
                do {
                    image = UIImage(data: try await HAClient(server: settings.server).snapshot(camera))
                    date = Date()
                    message = nil
                } catch is CancellationError {
                } catch { if !Task.isCancelled { message = error.localizedDescription } }
            }
    }
}

/// Live video from Home Assistant, or a fresh picture every second when video isn't available.
struct LiveView: View {
    let settings: AppSettings
    let camera: CameraSetup
    @StateObject private var live = LiveModel()

    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                // Video never starts unless it already has a view, so this sits under the picture until it's moving.
                if let player = live.player { PlayerView(player: player) }
                if !live.isPlaying {
                    CameraTile(name: camera.name, image: live.image, imageDate: live.imageDate, event: nil, message: live.message)
                }
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            Label(live.status, systemImage: live.isPlaying ? "dot.radiowaves.left.and.right" : "photo")
                .font(.subheadline).foregroundStyle(.secondary)
                .accessibilityIdentifier("live-status")
            Spacer()
        }
        .navigationTitle(camera.name)
        .navigationBarTitleDisplayMode(.inline)
        .task { await live.run(settings, camera) }
        .onDisappear { live.stop() }
    }
}

@MainActor
final class LiveModel: ObservableObject {
    @Published private(set) var player: AVPlayer?
    @Published private(set) var image: UIImage?
    @Published private(set) var imageDate: Date?
    @Published private(set) var message: String?
    @Published private(set) var isPlaying = false
    @Published private var pictureStatus = "Connecting…"
    var status: String { isPlaying ? "Live video" : pictureStatus }

    func run(_ settings: AppSettings, _ camera: CameraSetup) async {
        if let old = SharedStore.latestImage(camera: camera.entityID) {
            image = UIImage(data: old.data)
            imageDate = old.date
        }
        // Pictures appear straight away, and stop once video takes over.
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.showPictures(settings, camera) }
            if camera.canStream, await playVideo(settings, camera) { group.cancelAll() }
        }
    }

    func stop() {
        player?.pause()
        player = nil
        isPlaying = false
    }

    private func playVideo(_ settings: AppSettings, _ camera: CameraSetup) async -> Bool {
        let socket = HASocket(server: settings.server)
        defer { Task { await socket.close() } }
        do {
            try await socket.connect()
            let reply = try await socket.command("camera/stream", ["entity_id": .string(camera.entityID), "format": .string("hls")], timeout: 20)
            guard let path = reply["url"]?.stringValue, let url = settings.server.url(path: path) else { return false }
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            let player = AVPlayer(url: url)
            player.isMuted = true
            player.allowsExternalPlayback = true
            self.player = player
            player.play()
            // Home Assistant needs a few seconds to start a stream.
            for _ in 0..<60 {
                try await Task.sleep(nanoseconds: 500_000_000)
                if player.currentItem?.status == .failed { break }
                if player.timeControlStatus == .playing {
                    isPlaying = true
                    return true
                }
            }
        } catch {}
        stop()
        return false
    }

    private func showPictures(_ settings: AppSettings, _ camera: CameraSetup) async {
        let client = HAClient(server: settings.server)
        while !Task.isCancelled {
            do {
                let picture = try await client.snapshot(camera, width: 1280)
                if Task.isCancelled { return }
                image = UIImage(data: picture)
                imageDate = Date()
                message = nil
                pictureStatus = "Live pictures, about one a second"
            } catch {
                if Task.isCancelled { return }
                message = error.localizedDescription
                pictureStatus = "Trying again…"
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
    }
}

struct PlayerView: UIViewControllerRepresentable {
    let player: AVPlayer

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let c = AVPlayerViewController()
        c.player = player
        return c
    }
    func updateUIViewController(_ c: AVPlayerViewController, context: Context) {}
}
