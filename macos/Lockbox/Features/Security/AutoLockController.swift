import AppKit

final class AutoLockController {
    enum LockReason {
        case idle
        case screenLock
    }

    static let timeoutKey = "autoLockSeconds"
    static let defaultTimeout = 300

    static var timeoutSeconds: Int {
        UserDefaults.standard.object(forKey: timeoutKey) as? Int ?? defaultTimeout
    }

    var onLockRequested: ((LockReason) -> Void)?

    private var timer: Timer?
    private var monitor: Any?
    private var lastActivity = Date()
    private var armed = false

    init() {
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(
            self,
            selector: #selector(lockNow),
            name: NSWorkspace.screensDidSleepNotification,
            object: nil
        )
        workspace.addObserver(
            self,
            selector: #selector(lockNow),
            name: NSWorkspace.willSleepNotification,
            object: nil
        )
        workspace.addObserver(
            self,
            selector: #selector(lockNow),
            name: NSWorkspace.sessionDidResignActiveNotification,
            object: nil
        )
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(lockNow),
            name: Notification.Name("com.apple.screenIsLocked"),
            object: nil
        )
    }

    deinit {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
        disarm()
    }

    func arm() {
        armed = true
        lastActivity = Date()
        if monitor == nil {
            monitor = NSEvent.addLocalMonitorForEvents(
                matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
            ) { [weak self] event in
                self?.lastActivity = Date()
                return event
            }
        }
        if timer == nil {
            let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
                self?.tick()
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
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }

    @objc private func lockNow() {
        guard armed else { return }
        onLockRequested?(.screenLock)
    }

    private func tick() {
        guard armed else { return }
        let timeout = Self.timeoutSeconds
        guard timeout > 0 else { return }
        if Date().timeIntervalSince(lastActivity) >= TimeInterval(timeout) {
            onLockRequested?(.idle)
        }
    }
}
