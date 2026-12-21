import AVFoundation
import CarPlay
import UIKit

/// CarPlay template scene.
///
/// This scene only ever connects when the app is signed with a profile that grants a
/// CarPlay entitlement (com.apple.developer.carplay-video for DrivePlayCarPlay). With the
/// sideload build iOS never shows DrivePlay on the car screen at all, so this file is
/// compiled into both targets but is only *exercised* by DrivePlayCarPlay.
///
/// Design follows Apple's documented CarPlay video model (iOS 26.4+, WWDC26 session 212,
/// "Integrating your video app with CarPlay"), which is also what CarTV 1.1.6 does:
///   * browsing UI = system templates only (we never draw on the car screen ourselves),
///   * each playable list item carries a CPPlaybackConfiguration with preferredPresentation .video,
///   * the video itself is an AVPlayer item that iOS routes to the car's video surface
///     over AirPlay video **only when the car reports video is allowed (parked)**;
///     otherwise CarPlay automatically falls back to audio-only Now Playing.
/// Parked-only enforcement is therefore done by iOS and the vehicle, not by this app.
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate, CPSessionConfigurationDelegate {
    private var interfaceController: CPInterfaceController?
    private var sessionConfiguration: CPSessionConfiguration?
    private var rootList: CPListTemplate?

    // MARK: Connection

    func templateApplicationScene(_ scene: CPTemplateApplicationScene,
                                  didConnect interfaceController: CPInterfaceController) {
        self.interfaceController = interfaceController
        let config = CPSessionConfiguration(delegate: self)
        sessionConfiguration = config

        var supportsVideo = false
        #if DRIVEPLAY_SDK_CP_VIDEO
        if #available(iOS 26.4, *) { supportsVideo = config.supportsVideoPlayback }
        #else
        dlog("carplay", "built with an iOS SDK older than 26.4: CarPlay video API not compiled in", error: true)
        #endif
        dlog("carplay", "template scene connected: supportsVideoPlayback=\(supportsVideo) " +
             "limitedUI=\(config.limitedUserInterfaces.rawValue) contentStyle=\(config.contentStyle.rawValue) " +
             "route=\(CapabilityProbe.describeRoute())")
        CapabilityProbe.shared.carPlayConnected = true
        CapabilityProbe.shared.carPlaySupportsVideo = supportsVideo
        PlaybackEngine.shared.activateAudioSession()

        let root = makeRootTemplate(supportsVideo: supportsVideo)
        rootList = root
        interfaceController.setRootTemplate(root, animated: false) { ok, err in
            dlog("carplay", "setRootTemplate ok=\(ok) err=\(err?.localizedDescription ?? "nil")", error: !ok)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(libraryChanged),
                                               name: .drivePlayItemChanged, object: nil)
    }

    func templateApplicationScene(_ scene: CPTemplateApplicationScene,
                                  didDisconnectInterfaceController interfaceController: CPInterfaceController) {
        dlog("carplay", "template scene disconnected")
        self.interfaceController = nil
        sessionConfiguration = nil
        CapabilityProbe.shared.carPlayConnected = false
        CapabilityProbe.shared.carPlaySupportsVideo = nil
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: CPSessionConfigurationDelegate

    func sessionConfiguration(_ sessionConfiguration: CPSessionConfiguration,
                              limitedUserInterfacesChanged limitedUserInterfaces: CPLimitableUserInterface) {
        // Changes here typically mean the vehicle started/stopped moving.
        dlog("carplay", "limitedUserInterfaces changed: \(limitedUserInterfaces.rawValue)")
    }

    func sessionConfiguration(_ sessionConfiguration: CPSessionConfiguration,
                              contentStyleChanged contentStyle: CPContentStyle) {
        dlog("carplay", "contentStyle changed: \(contentStyle.rawValue)")
    }

    // MARK: Templates

    private func makeRootTemplate(supportsVideo: Bool) -> CPListTemplate {
        var sections: [CPListSection] = []
        if !supportsVideo {
            let info = CPListItem(text: "Video not available in this car",
                                  detailText: "This head unit doesn't advertise CarPlay video. Audio only.")
            info.isEnabled = false
            sections.append(CPListSection(items: [info], header: "Status", sectionIndexTitle: nil))
        }
        let resume = ResumeStore.shared
        let cont = resume.continueWatching.prefix(8).compactMap { rec -> CPListItem? in
            guard let url = Self.url(forKey: rec.key) else { return nil }
            return makeItem(title: rec.title, detail: "\(Int(rec.progress * 100))% watched", url: url,
                            elapsed: rec.position, duration: rec.duration)
        }
        if !cont.isEmpty { sections.append(CPListSection(items: cont, header: "Continue Watching", sectionIndexTitle: nil)) }

        let local = LocalLibrary.shared.videos.filter(\.avPlayable).prefix(CPListTemplate.maximumItemCount).map { v in
            makeItem(title: v.title, detail: ByteCountFormatter.string(fromByteCount: v.size, countStyle: .file), url: v.url,
                     elapsed: resume.position(for: v.url) ?? 0, duration: 0)
        }
        sections.append(CPListSection(items: local.isEmpty
            ? [CPListItem(text: "No videos yet", detailText: "Import MP4/MOV files in DrivePlay on your iPhone")]
            : Array(local), header: "Local Files", sectionIndexTitle: nil))

        let t = CPListTemplate(title: "DrivePlay", sections: sections)
        t.tabTitle = "Library"
        t.tabImage = UIImage(systemName: "film")
        return t
    }

    private func makeItem(title: String, detail: String, url: URL, elapsed: Double, duration: Double) -> CPListItem {
        let item = CPListItem(text: title, detailText: detail, image: UIImage(systemName: "play.rectangle.fill"))
        item.accessoryType = .none
        #if DRIVEPLAY_SDK_CP_VIDEO
        if #available(iOS 26.4, *) {
            item.playbackConfiguration = CarPlayVideoCompat.videoConfiguration(elapsed: elapsed, duration: duration)
        }
        #endif
        item.handler = { [weak self] _, completion in
            MainActor.assumeIsolated {
                dlog("carplay", "selected \(title)")
                PlaybackEngine.shared.play(url: url, title: title)
                self?.showNowPlaying()
            }
            completion()
        }
        // Thumbnail, loaded async.
        if let v = LocalLibrary.shared.videos.first(where: { $0.url == url }) {
            Task { @MainActor in
                if let img = await LocalLibrary.shared.thumbnail(for: v) { item.setImage(img) }
            }
        }
        return item
    }

    private func showNowPlaying() {
        guard let ic = interfaceController else { return }
        let np = CPNowPlayingTemplate.shared
        if ic.topTemplate === np { return }
        ic.pushTemplate(np, animated: true) { ok, err in
            dlog("carplay", "push NowPlaying ok=\(ok) err=\(err?.localizedDescription ?? "nil")", error: !ok)
        }
    }

    @objc private func libraryChanged() {
        guard let root = rootList else { return }
        var supportsVideo = false
        #if DRIVEPLAY_SDK_CP_VIDEO
        if #available(iOS 26.4, *) { supportsVideo = sessionConfiguration?.supportsVideoPlayback ?? false }
        #endif
        root.updateSections(makeRootTemplate(supportsVideo: supportsVideo).sections)
    }

    private static func url(forKey key: String) -> URL? {
        if key.hasPrefix("file:") {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            return docs.appendingPathComponent(String(key.dropFirst(5)))
        }
        return URL(string: key)
    }
}

// DRIVEPLAY_SDK_CP_VIDEO is set by scripts/build_ipa.sh when the iOS SDK is 26.4 or newer
// (the SDK that introduced CPPlaybackConfiguration / supportsVideoPlayback).
#if DRIVEPLAY_SDK_CP_VIDEO
/// Isolates the iOS 26.4 CPPlaybackConfiguration call so the one uncertain line is easy to fix.
///
/// VERIFIED (Apple docs): init(preferredPresentation:playbackAction:elapsedTime:duration:),
/// iOS 26.4+, Presentation has .video / .audio (Apple sample code).
/// UNVERIFIED: the case names of CPPlaybackConfiguration.Action (Apple's enum page was not
/// retrievable). We build it from raw value 0 (the first case of the Objective-C NS_ENUM).
/// If Xcode reports an error on that line, type `CPPlaybackConfiguration.Action.` and pick
/// the "play" case from autocomplete.
@available(iOS 26.4, *)
enum CarPlayVideoCompat {
    @MainActor
    static func videoConfiguration(elapsed: Double, duration: Double) -> CPPlaybackConfiguration {
        let action = CPPlaybackConfiguration.Action(rawValue: 0)!
        return CPPlaybackConfiguration(preferredPresentation: .video,
                                       playbackAction: action,
                                       elapsedTime: CMTime(seconds: elapsed, preferredTimescale: 600),
                                       duration: duration > 0 ? CMTime(seconds: duration, preferredTimescale: 600) : .invalid)
    }
}
#endif
