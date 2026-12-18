import UIKit
import SwiftUI

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        FontRegistry.registerBundledFonts()
        return true
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = KioskWindow(windowScene: windowScene)
        window.rootViewController = KioskHostingController(rootView: RootView().environmentObject(AppModel.shared))
        window.makeKeyAndVisible()
        self.window = window
        Task { @MainActor in AppModel.shared.kiosk.sceneDidBecomeActive() }
        #if !targetEnvironment(simulator)
        Task { @MainActor in TetheredCamera.shared.activate() } // asks once for permission to control USB cameras
        #endif
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        Task { @MainActor in AppModel.shared.kiosk.sceneDidBecomeActive() }
    }

    func sceneWillResignActive(_ scene: UIScene) {
        Task { @MainActor in AppModel.shared.kiosk.sceneWillResignActive() }
    }
}

/// Sees every touch before SwiftUI does, so idle timeout works on every screen without per-view wiring.
final class KioskWindow: UIWindow {
    override func sendEvent(_ event: UIEvent) {
        if event.type == .touches, event.allTouches?.contains(where: { $0.phase == .began }) == true {
            Task { @MainActor in AppModel.shared.touch() }
        }
        super.sendEvent(event)
    }
}

/// Hides status bar and home indicator, and defers system edge gestures (kiosk).
final class KioskHostingController<Content: View>: UIHostingController<Content> {
    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { .all }
}
