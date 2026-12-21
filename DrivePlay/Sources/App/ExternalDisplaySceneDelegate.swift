import AVFoundation
import UIKit

/// Shown when iOS gives the app a second screen (USB-C/HDMI adapter, or an AirPlay
/// receiver used as an extended display). iOS decides when this exists; the app never
/// tries to obtain a display on its own.
///
/// CarTV declares the same scene role. Whether a CarPlay head unit's "video in car"
/// receiver is ever offered to apps as an external display is UNVERIFIED; the
/// diagnostics log ("configurationForConnecting role=...") will tell us on your car.
final class ExternalDisplaySceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let ws = scene as? UIWindowScene else { return }
        let screen = ws.screen
        dlog("external", "external display connected: bounds=\(screen.bounds.size) scale=\(screen.scale) maxFPS=\(screen.maximumFramesPerSecond)")
        let w = UIWindow(windowScene: ws)
        w.rootViewController = ExternalPlayerViewController()
        w.isHidden = false
        window = w
        Task { @MainActor in CapabilityProbe.shared.refresh() }
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        dlog("external", "external display disconnected")
        window = nil
        Task { @MainActor in CapabilityProbe.shared.refresh() }
    }
}

/// Full-screen AVPlayerLayer bound to the shared player.
final class ExternalPlayerViewController: UIViewController {
    private let playerView = PlayerLayerView()
    private let label = UILabel()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        playerView.frame = view.bounds
        playerView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(playerView)
        label.text = "DrivePlay — choose a video on your iPhone"
        label.textColor = .secondaryLabel
        label.font = .systemFont(ofSize: 28, weight: .semibold)
        label.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(label)
        NSLayoutConstraint.activate([label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                                     label.centerYAnchor.constraint(equalTo: view.centerYAnchor)])
        MainActor.assumeIsolated {
            playerView.playerLayer.player = PlaybackEngine.shared.player
            playerView.playerLayer.videoGravity = PlaybackEngine.shared.videoGravity
        }
        NotificationCenter.default.addObserver(forName: .drivePlayItemChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.label.isHidden = true }
        }
    }
}

/// UIView whose backing layer is an AVPlayerLayer.
final class PlayerLayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}
