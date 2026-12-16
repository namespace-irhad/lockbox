import AppKit

@MainActor
final class AutoLockController {
    enum LockReason {
        case idle
        case screenLock
    }

    private static let idleCheckInterval: TimeInterval = 5
    private static let screenLockedNotification = Notification.Name("com.apple.screenIsLocked")

    private(set) static var timeoutSeconds = 0

    static func setTimeout(seconds: Int) {
        timeoutSeconds = seconds
        UserDefaults.standard.set(seconds, forKey: PreferenceKey.autoLockSeconds)
    }

    var onLockRequested: ((LockReason) -> Void)?

    private var timer: Timer?
    private var monitor: Any?
    private var napGuard: NSObjectProtocol?
    private var lastActivity = Date()
    private var armed = false

    init() {
        Self.timeoutSeconds = UserDefaults.standard.integer(forKey: PreferenceKey.autoLockSeconds)
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [
            NSWorkspace.screensDidSleepNotification,
            NSWorkspace.willSleepNotification,
            NSWorkspace.sessionDidResignActiveNotification,
        ] {
            workspace.addObserver(self, selector: #selector(lockNow), name: name, object: nil)
        }
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(lockNow),
            name: Self.screenLockedNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(lockIfIdle),
            name: NSApplication.didBecomeActiveNotification,
            object: nil
        )
    }

    func arm() {
        armed = true
        lastActivity = Date()
        if napGuard == nil {
            napGuard = ProcessInfo.processInfo.beginActivity(
                options: .userInitiatedAllowingIdleSystemSleep,
                reason: "Auto-lock timer"
            )
        }
        if monitor == nil {
            monitor = NSEvent.addLocalMonitorForEvents(
                matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
            ) { [weak self] event in
                self?.lastActivity = Date()
                return event
            }
        }
        if timer == nil {
            let timer = Timer(timeInterval: Self.idleCheckInterval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.lockIfIdle()
                }
            }
            timer.tolerance = 2
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
    }

    func disarm() {
        armed = false
        timer?.invalidate()
        timer = nil
        if let napGuard {
            ProcessInfo.processInfo.endActivity(napGuard)
            self.napGuard = nil
        }
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }

    @objc private func lockNow() {
        onLockRequested?(.screenLock)
    }

    @objc private func lockIfIdle() {
        let timeout = Self.timeoutSeconds
        guard armed, timeout > 0 else { return }
        if Date().timeIntervalSince(lastActivity) >= TimeInterval(timeout) {
            onLockRequested?(.idle)
        }
    }
}
