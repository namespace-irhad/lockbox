import AppKit

@main
enum LockboxMain {
    @MainActor
    static func main() {
        PreferenceDefault.register()
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) {
            app.run()
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let appState = AppState()
    private let mainMenu = MainMenu()
    private lazy var windowController = MainWindowController(appState: appState)
    private var statusItemController: StatusItemController?
    private var globalAccessController: GlobalAccessController?
    private var cliServer: CLIServer?

    func applicationWillFinishLaunching(_ notification: Notification) {
        AppearanceMode.saved.apply()
        DockVisibility.apply()
        NSApp.mainMenu = mainMenu.make(appWideTarget: windowController)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        windowController.start(showWindow: !LoginLaunch.wasLaunchedAtLogin)
        let globalAccess = GlobalAccessController(appState: appState) { [weak self] in
            self?.windowController.bringToFront()
        }
        globalAccessController = globalAccess
        statusItemController = StatusItemController(
            appState: appState,
            openWindow: { [weak self] in self?.windowController.bringToFront() },
            openSettings: { [weak self] in self?.windowController.openSettings(nil) },
            presentUnlock: { globalAccess.presentUnlock() }
        )
        cliServer = CLIServer(
            appState: appState,
            unlockPrompt: CLIUnlockWait.Prompt(
                present: { globalAccess.presentUnlock(for: $0, onDismiss: $1) },
                cancel: globalAccess.cancelUnlock
            )
        )
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        windowController.bringToFront()
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        appState.confirmLeaveEditor() ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        cliServer?.stop()
        appState.clipboard.clearIfOurs()
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let unlocked = appState.security.stage == .unlocked
        menu.addItem(dockItem(
            String(localized: "New Secret"),
            action: #selector(dockNewSecret),
            enabled: unlocked
        ))
        menu.addItem(dockItem(
            String(localized: "Lock Vault"),
            action: #selector(dockLockVault),
            enabled: unlocked && !appState.isBusy
        ))
        return menu
    }

    private func dockItem(_ title: String, action: Selector, enabled: Bool) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.isEnabled = enabled
        return item
    }

    @objc private func dockNewSecret() {
        windowController.bringToFront()
        appState.newSecret()
    }

    @objc private func dockLockVault() {
        NSApp.activate(ignoringOtherApps: true)
        appState.lock()
    }
}
