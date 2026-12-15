import UIKit

/// Stub: the kiosk agent implements idle timeout, display sleep prevention, recovery.
@MainActor
final class KioskManager {
    func noteActivity() {}
    func sceneDidBecomeActive() { UIApplication.shared.isIdleTimerDisabled = true }
    func sceneWillResignActive() {}
}
