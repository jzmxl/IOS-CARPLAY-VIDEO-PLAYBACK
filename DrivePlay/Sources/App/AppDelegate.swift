import CarPlay
import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        dlog("app", "launch \(Bundle.main.bundleIdentifier ?? "?") \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] ?? "")")
        dlog("app", CapabilityProbe.shared.report())
        _ = PlaybackEngine.shared
        return true
    }

    func application(_ application: UIApplication,
                     configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        // Every scene role the system offers us is logged: this is how we learn what the
        // car / iOS actually hands the app (CarPlay template scene, external display, ...).
        dlog("scene", "configurationForConnecting role=\(connectingSceneSession.role.rawValue)")
        let name: String
        switch connectingSceneSession.role {
        case .windowExternalDisplayNonInteractive: name = "External Display"
        case .carTemplateApplication: name = "CarPlay"
        default: name = "Phone"
        }
        return UISceneConfiguration(name: name, sessionRole: connectingSceneSession.role)
    }

    func application(_ application: UIApplication, didDiscardSceneSessions sceneSessions: Set<UISceneSession>) {
        for s in sceneSessions { dlog("scene", "discarded role=\(s.role.rawValue)") }
    }
}
