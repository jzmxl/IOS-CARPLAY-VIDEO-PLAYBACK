import SwiftUI
import UIKit

final class PhoneSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let ws = scene as? UIWindowScene else { return }
        let w = UIWindow(windowScene: ws)
        w.rootViewController = UIHostingController(rootView: RootView())
        w.overrideUserInterfaceStyle = .dark
        w.tintColor = UIColor(Theme.accent)
        w.makeKeyAndVisible()
        window = w
        dlog("scene", "phone scene connected")
    }

    func sceneDidBecomeActive(_ scene: UIScene) { CapabilityProbe.shared.refresh() }
}
