import AVFoundation
import AVKit
import SwiftUI

struct PlayerScreen: View {
    @ObservedObject private var engine = PlaybackEngine.shared
    @State private var audioGroup: AVMediaSelectionGroup?
    @State private var audioOptions: [AVMediaSelectionOption] = []
    @State private var subGroup: AVMediaSelectionGroup?
    @State private var subOptions: [AVMediaSelectionOption] = []
    @State private var fullScreen = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    video
                    if let err = engine.lastError {
                        Label(err, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote).foregroundStyle(.orange).padding().card()
                    }
                    transport
                    outputCard
                    optionsCard
                }
                .padding()
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(engine.title.isEmpty ? "Player" : engine.title)
            .navigationBarTitleDisplayMode(.inline)
            .task(id: engine.currentURL) { await loadTracks() }
            .fullScreenCover(isPresented: $fullScreen) { FullScreenPlayer() }
        }
    }

    private var video: some View {
        ZStack {
            PlayerLayerRepresentable(gravity: engine.videoGravity)
            if engine.isExternalPlaybackActive {
                VStack(spacing: 8) {
                    Image(systemName: "airplayvideo").font(.largeTitle).foregroundStyle(Theme.gradient)
                    Text("Playing on external display").font(.headline)
                    Text(CapabilityProbe.describeRoute()).font(.caption).foregroundStyle(.secondary)
                }
            } else if engine.currentURL == nil {
                Text("Choose a video in Library").foregroundStyle(.secondary)
            }
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .background(Color.black)
        .clipShape(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
        .onTapGesture(count: 2) { if engine.currentURL != nil { fullScreen = true } }
    }

    private var transport: some View {
        VStack(spacing: 10) {
            Slider(value: Binding(get: { engine.currentTime }, set: { engine.seek(to: $0) }),
                   in: 0...max(engine.duration, 1))
            HStack {
                Text(fmt(engine.currentTime)).monospacedDigit()
                Spacer()
                Text(fmt(engine.duration)).monospacedDigit()
            }.font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 36) {
                Button { engine.seek(by: -15) } label: { Image(systemName: "gobackward.15") }
                Button { engine.togglePlayPause() } label: {
                    Image(systemName: engine.isPlaying ? "pause.circle.fill" : "play.circle.fill").font(.system(size: 54))
                }
                Button { engine.seek(by: 30) } label: { Image(systemName: "goforward.30") }
                Button { fullScreen = true } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                    .disabled(engine.currentURL == nil)
            }
            .font(.title2)
        }
        .padding().card()
    }

    /// The AirPlay picker is the key experiment for the sideload build: if the car's
    /// "video in car" receiver ever appears here, DrivePlay can send video to it without
    /// any CarPlay entitlement. Every route change is logged in Diagnostics.
    private var outputCard: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("Video output").font(.headline)
                Text(engine.isExternalPlaybackActive ? "External (AirPlay video) — ACTIVE" : "This iPhone")
                    .font(.footnote).foregroundStyle(engine.isExternalPlaybackActive ? .green : .secondary)
            }
            Spacer()
            RoutePicker().frame(width: 44, height: 44)
        }
        .padding().card()
    }

    private var optionsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Speed", selection: $engine.rate) {
                ForEach([0.5, 0.75, 1.0, 1.25, 1.5, 2.0] as [Float], id: \.self) { Text("\($0, specifier: "%g")×").tag($0) }
            }.pickerStyle(.segmented)
            Picker("Aspect", selection: $engine.videoGravity) {
                Text("Fit").tag(AVLayerVideoGravity.resizeAspect)
                Text("Fill").tag(AVLayerVideoGravity.resizeAspectFill)
                Text("Stretch").tag(AVLayerVideoGravity.resize)
            }.pickerStyle(.segmented)
            if let g = audioGroup, audioOptions.count > 1 {
                Menu {
                    ForEach(audioOptions, id: \.self) { o in Button(o.displayName) { engine.select(o, in: g) } }
                } label: { Label("Audio track", systemImage: "waveform") }
            }
            if let g = subGroup, !subOptions.isEmpty {
                Menu {
                    Button("Off") { engine.select(nil, in: g) }
                    ForEach(subOptions, id: \.self) { o in Button(o.displayName) { engine.select(o, in: g) } }
                } label: { Label("Subtitles", systemImage: "captions.bubble") }
            }
        }
        .padding().card()
    }

    private func loadTracks() async {
        if let r = await engine.options(for: .audible) { audioGroup = r.0; audioOptions = r.1 } else { audioGroup = nil; audioOptions = [] }
        if let r = await engine.options(for: .legible) { subGroup = r.0; subOptions = r.1 } else { subGroup = nil; subOptions = [] }
    }

    private func fmt(_ s: Double) -> String {
        guard s.isFinite, s > 0 else { return "0:00" }
        let t = Int(s)
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
    }
}

/// Full-screen phone playback using the system player UI.
struct FullScreenPlayer: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let vc = AVPlayerViewController()
        vc.player = PlaybackEngine.shared.player
        vc.allowsPictureInPicturePlayback = true
        vc.videoGravity = PlaybackEngine.shared.videoGravity
        return vc
    }
    func updateUIViewController(_ vc: AVPlayerViewController, context: Context) {}
}

struct PlayerLayerRepresentable: UIViewRepresentable {
    var gravity: AVLayerVideoGravity
    func makeUIView(context: Context) -> PlayerLayerView {
        let v = PlayerLayerView()
        v.playerLayer.player = PlaybackEngine.shared.player
        return v
    }
    func updateUIView(_ v: PlayerLayerView, context: Context) { v.playerLayer.videoGravity = gravity }
}

struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.prioritizesVideoDevices = true
        v.activeTintColor = UIColor(Theme.accent)
        v.tintColor = .white
        return v
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
