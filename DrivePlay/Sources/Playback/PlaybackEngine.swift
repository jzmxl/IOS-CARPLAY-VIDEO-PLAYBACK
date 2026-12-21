import AVFoundation
import MediaPlayer
import UIKit

/// Single shared AVPlayer for the whole app (phone UI, external display, CarPlay).
///
/// Why AVPlayer and not VLC: Apple's CarPlay video design (iOS 26.4+, WWDC26 session 212)
/// plays video to the car over the *AirPlay video* route, which only AVFoundation's
/// external-playback machinery drives. CarTV 1.1.6 confirms this: its car path is an
/// AVPlayer with allowsExternalPlayback ("system AirPlay video (template session)"), and it
/// only uses MobileVLCKit to *decode* formats AVPlayer can't, re-encoding them into a
/// local HLS stream that AVPlayer then sends to the car.
@MainActor
final class PlaybackEngine: NSObject, ObservableObject {
    static let shared = PlaybackEngine()

    let player = AVPlayer()

    @Published private(set) var currentURL: URL?
    @Published private(set) var title: String = ""
    @Published private(set) var isPlaying = false
    @Published private(set) var isExternalPlaybackActive = false
    @Published private(set) var itemStatus: String = "idle"
    @Published private(set) var lastError: String?
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var duration: Double = 0
    @Published var rate: Float = 1.0 { didSet { if isPlaying { player.rate = rate } } }
    @Published var videoGravity: AVLayerVideoGravity = .resizeAspect

    private var observations: [NSKeyValueObservation] = []
    private var timeObserver: Any?
    private var itemObservations: [NSKeyValueObservation] = []
    private let resume = ResumeStore.shared

    override private init() {
        super.init()
        // Allow the video (not just the audio) to leave the phone over AirPlay video,
        // which is the transport CarPlay "video in car" uses.
        player.allowsExternalPlayback = true
        player.usesExternalPlaybackWhileExternalScreenIsActive = true
        player.preventsDisplaySleepDuringVideoPlayback = true

        observations.append(player.observe(\.isExternalPlaybackActive, options: [.initial, .new]) { p, _ in
            let active = p.isExternalPlaybackActive
            Task { @MainActor in
                PlaybackEngine.shared.isExternalPlaybackActive = active
                dlog("player", "isExternalPlaybackActive=\(active) route=\(CapabilityProbe.describeRoute())")
                CapabilityProbe.shared.refresh()
            }
        })
        observations.append(player.observe(\.timeControlStatus, options: [.new]) { p, _ in
            let status = p.timeControlStatus
            let reason = p.reasonForWaitingToPlay?.rawValue ?? ""
            Task { @MainActor in
                PlaybackEngine.shared.isPlaying = status == .playing
                dlog("player", "timeControlStatus=\(status.rawValue) \(reason)")
            }
        })
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 1, preferredTimescale: 2), queue: .main) { t in
            MainActor.assumeIsolated {
                let e = PlaybackEngine.shared
                e.currentTime = t.seconds.isFinite ? t.seconds : 0
                if let d = e.player.currentItem?.duration.seconds, d.isFinite { e.duration = d }
                if let url = e.currentURL, Int(e.currentTime) % 5 == 0 {
                    e.resume.save(position: e.currentTime, duration: e.duration, for: url)
                }
                e.updateNowPlaying()
            }
        }
        NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in
                let e = PlaybackEngine.shared
                if let url = e.currentURL { e.resume.markFinished(url) }
                dlog("player", "played to end")
            }
        }
        NotificationCenter.default.addObserver(forName: AVPlayerItem.newErrorLogEntryNotification, object: nil, queue: .main) { n in
            let ev = (n.object as? AVPlayerItem)?.errorLog()?.events.last
            let msg = "errorLog domain=\(ev?.errorDomain ?? "") code=\(ev?.errorStatusCode ?? 0) \(ev?.errorComment ?? "")"
            Task { @MainActor in dlog("player", msg, error: true) }
        }
        setupRemoteCommands()
    }

    // MARK: Audio session

    func activateAudioSession() {
        let s = AVAudioSession.sharedInstance()
        do {
            // .longFormVideo tells the system this is film/TV content, so route pickers and
            // CarPlay treat it as a video source (same policy CarTV requests).
            try s.setCategory(.playback, mode: .moviePlayback, policy: .longFormVideo)
            try s.setActive(true)
            dlog("audio", "session active: playback/moviePlayback/longFormVideo, route=\(CapabilityProbe.describeRoute())")
        } catch {
            dlog("audio", "longFormVideo policy rejected (\(error.localizedDescription)); falling back to default policy", error: true)
            try? s.setCategory(.playback, mode: .moviePlayback)
            try? s.setActive(true)
        }
    }

    // MARK: Playback

    func play(url: URL, title: String, startAt: Double? = nil) {
        activateAudioSession()
        lastError = nil
        currentURL = url
        self.title = title
        let item = AVPlayerItem(url: url)
        item.externalMetadata = Self.metadata(title: title)
        itemObservations = [item.observe(\.status, options: [.new]) { it, _ in
            let status = it.status
            let err = it.error?.localizedDescription
            Task { @MainActor in
                let e = PlaybackEngine.shared
                switch status {
                case .readyToPlay:
                    e.itemStatus = "ready"
                    dlog("player", "item ready: \(title) external=\(e.player.isExternalPlaybackActive)")
                case .failed:
                    e.itemStatus = "failed"
                    e.lastError = Self.explain(err)
                    dlog("player", "item FAILED: \(err ?? "unknown")", error: true)
                default:
                    e.itemStatus = "loading"
                }
            }
        }]
        player.replaceCurrentItem(with: item)
        let start = startAt ?? resume.position(for: url)
        if let start, start > 5 {
            player.seek(to: CMTime(seconds: start, preferredTimescale: 600))
            dlog("player", "resuming at \(Int(start))s")
        }
        resume.recordOpened(url: url, title: title)
        player.playImmediately(atRate: rate)
        dlog("player", "play \(url.isFileURL ? "file" : "stream"): \(title)")
        NotificationCenter.default.post(name: .drivePlayItemChanged, object: nil)
    }

    func togglePlayPause() {
        if player.timeControlStatus == .paused { player.playImmediately(atRate: rate) } else { player.pause() }
    }

    func seek(by seconds: Double) {
        let t = max(0, player.currentTime().seconds + seconds)
        player.seek(to: CMTime(seconds: t, preferredTimescale: 600))
    }

    func seek(to seconds: Double) {
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600))
    }

    func stop() {
        if let url = currentURL { resume.save(position: currentTime, duration: duration, for: url) }
        player.pause()
        player.replaceCurrentItem(with: nil)
        currentURL = nil
        title = ""
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    // MARK: Tracks (audio language / subtitles)

    func options(for characteristic: AVMediaCharacteristic) async -> (AVMediaSelectionGroup, [AVMediaSelectionOption])? {
        guard let asset = player.currentItem?.asset,
              let group = try? await asset.loadMediaSelectionGroup(for: characteristic) else { return nil }
        return (group, group.options)
    }

    func select(_ option: AVMediaSelectionOption?, in group: AVMediaSelectionGroup) {
        player.currentItem?.select(option, in: group)
        dlog("player", "selected \(option?.displayName ?? "off") in group")
    }

    // MARK: Now Playing / remote commands (also drives CarPlay's Now Playing screen)

    private func updateNowPlaying() {
        guard currentURL != nil else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? rate : 0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
        ]
    }

    private func setupRemoteCommands() {
        let c = MPRemoteCommandCenter.shared()
        // Remote-command handlers are delivered on the main thread.
        c.playCommand.addTarget { _ in MainActor.assumeIsolated { PlaybackEngine.shared.player.play() }; return .success }
        c.pauseCommand.addTarget { _ in MainActor.assumeIsolated { PlaybackEngine.shared.player.pause() }; return .success }
        c.togglePlayPauseCommand.addTarget { _ in MainActor.assumeIsolated { PlaybackEngine.shared.togglePlayPause() }; return .success }
        c.skipForwardCommand.preferredIntervals = [30]
        c.skipForwardCommand.addTarget { _ in MainActor.assumeIsolated { PlaybackEngine.shared.seek(by: 30) }; return .success }
        c.skipBackwardCommand.preferredIntervals = [15]
        c.skipBackwardCommand.addTarget { _ in MainActor.assumeIsolated { PlaybackEngine.shared.seek(by: -15) }; return .success }
        c.changePlaybackPositionCommand.addTarget { ev in
            guard let e = ev as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let pos = e.positionTime
            MainActor.assumeIsolated { PlaybackEngine.shared.seek(to: pos) }
            return .success
        }
    }

    private static func metadata(title: String) -> [AVMetadataItem] {
        let m = AVMutableMetadataItem()
        m.identifier = .commonIdentifierTitle
        m.value = title as NSString
        m.extendedLanguageTag = "und"
        return [m]
    }

    /// Human-readable explanation for the common failure: a container/codec AVFoundation can't play.
    static func explain(_ error: String?) -> String {
        let e = error ?? "Unknown error"
        if e.contains("-11828") || e.contains("-11829") || e.lowercased().contains("cannot open") {
            return "\(e)\n\nThis file's format (often MKV/AVI or an unsupported codec) can't be played by AVPlayer. "
                + "AirPlay/CarPlay video needs AVPlayer, so these files need remuxing to MP4 or server-side transcoding (Jellyfin/Emby). "
                + "See docs/PHASE1_INVESTIGATION.md §6."
        }
        return e
    }
}

extension Notification.Name {
    static let drivePlayItemChanged = Notification.Name("drivePlayItemChanged")
}
