import UIKit

/// Unattended-kiosk duties: keeps the display awake, abandons idle guest sessions, recovers state on launch,
/// runs periodic maintenance, and tracks reliability signals for diagnostics.
@MainActor
final class KioskManager: ObservableObject {
    @Published private(set) var isGuidedAccessEnabled = UIAccessibility.isGuidedAccessEnabled
    @Published private(set) var memoryWarnings = 0
    let launchedAt = Date()

    /// Admin sessions close themselves after this long without a touch.
    static let adminIdleTimeout: TimeInterval = 300
    /// Back from background/inactive after this long → the guest is gone.
    static let backgroundResetAfter: TimeInterval = 60

    private var lastActivity = Date()
    private var resignedAt: Date?
    private var launched = false
    private var timers: [Timer] = []
    private var observers: [NSObjectProtocol] = []

    var uncleanShutdowns: Int { UserDefaults.standard.integer(forKey: "kiosk.uncleanShutdowns") }

    /// Screen brightness the kiosk forces while active (0.05...1), or nil to leave the system setting.
    var brightness: Double? {
        get { UserDefaults.standard.object(forKey: "kiosk.brightness") as? Double }
        set {
            UserDefaults.standard.set(newValue, forKey: "kiosk.brightness")
            if let newValue { UIScreen.main.brightness = CGFloat(newValue) }
            objectWillChange.send()
        }
    }

    func noteActivity() { lastActivity = Date() }

    func sceneDidBecomeActive() {
        if !launched { launch() }
        UIApplication.shared.isIdleTimerDisabled = true
        UserDefaults.standard.set(true, forKey: "kiosk.running")
        if let brightness { UIScreen.main.brightness = CGFloat(brightness) }
        if let resignedAt, Date().timeIntervalSince(resignedAt) > Self.backgroundResetAfter {
            AppModel.shared.isAdminPresented = false
            if AppModel.shared.screen != .welcome { AppModel.shared.reset() }
        }
        resignedAt = nil
        noteActivity()
    }

    func sceneWillResignActive() {
        resignedAt = Date()
        // Clean exit path: a crash while active leaves the marker set and is counted on next launch.
        UserDefaults.standard.set(false, forKey: "kiosk.running")
    }

    private func launch() {
        launched = true
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: "kiosk.running") {
            defaults.set(uncleanShutdowns + 1, forKey: "kiosk.uncleanShutdowns")
            defaults.set(Date(), forKey: "kiosk.lastUncleanShutdown")
        }

        let app = AppModel.shared
        let recovered = app.sessions.purge(retentionHours: app.config.localRetentionHours)
        app.uploads.start(recovered: recovered)
        RemoteSync.shared.start()

        timers = [
            Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in Task { @MainActor in self.checkIdle() } },
            Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { _ in Task { @MainActor in self.maintain() } },
        ]
        let nc = NotificationCenter.default
        observers = [
            nc.addObserver(forName: UIAccessibility.guidedAccessStatusDidChangeNotification, object: nil, queue: .main) { _ in
                Task { @MainActor in self.isGuidedAccessEnabled = UIAccessibility.isGuidedAccessEnabled }
            },
            nc.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { _ in
                Task { @MainActor in
                    self.memoryWarnings += 1
                    URLCache.shared.removeAllCachedResponses()
                }
            },
            nc.addObserver(forName: UIApplication.willTerminateNotification, object: nil, queue: .main) { _ in
                UserDefaults.standard.set(false, forKey: "kiosk.running")
            },
        ]
    }

    private func checkIdle() {
        let app = AppModel.shared
        let idle = Date().timeIntervalSince(lastActivity)
        if app.isAdminPresented {
            if idle > Self.adminIdleTimeout { app.isAdminPresented = false }
            return
        }
        let limit: TimeInterval
        switch app.screen {
        case .welcome: return
        // DeliveryScreen owns qrTimeout; this is only a safety net if it never fires.
        case .delivery: limit = app.config.qrTimeout + 30
        default: limit = app.config.sessionTimeout
        }
        if idle > limit { app.reset() }
    }

    private func maintain() {
        let app = AppModel.shared
        app.uploads.add(app.sessions.purge(retentionHours: app.config.localRetentionHours, protecting: app.session?.id))
        app.uploads.retryNow()
    }
}
