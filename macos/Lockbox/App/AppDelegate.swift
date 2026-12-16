import AppKit
import Sparkle

@main
enum LockboxMain {
    @MainActor
    static func main() {
        PreferenceDefault.register()
        let app = LockboxApplication.shared
        app.setActivationPolicy(.regular)
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) {
            app.run()
        }
    }
}

final class LockboxApplication: NSApplication {
    override func sendAction(_ action: Selector, to target: Any?, from sender: Any?) -> Bool {
        let isCut = action == #selector(NSText.cut(_:))
        guard isCut || action == #selector(NSText.copy(_:)),
              let clipboard = (delegate as? AppDelegate)?.clipboard,
              let textView = (target ?? self.target(forAction: action, to: nil, from: sender)) as? NSTextView,
              !(textView.delegate is NSSecureTextField),
              let selection = Self.selectedText(in: textView)
        else {
            return super.sendAction(action, to: target, from: sender)
        }
        let copied = clipboard.copy(selection, mark: .none)
        if copied, isCut {
            textView.delete(sender)
        }
        return copied
    }

    private static func selectedText(in textView: NSTextView) -> String? {
        let text = textView.string as NSString
        let selection = textView.selectedRanges
            .map { text.substring(with: $0.rangeValue) }
            .joined(separator: "\n")
        return selection.isEmpty ? nil : selection
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    #if DEBUG
    private static let isDebugBuild = true
    #else
    private static let isDebugBuild = false
    #endif

    private let appState = AppState()
    private let mainMenu = MainMenu()
    private let updater = SPUStandardUpdaterController(
        startingUpdater: !AppDelegate.isDebugBuild,
        updaterDelegate: nil,
        userDriverDelegate: nil
    )
    private lazy var windowController = MainWindowController(appState: appState)
    private var statusItemController: StatusItemController?
    private var globalAccessController: GlobalAccessController?
    private var cliServer: CLIServer?

    var clipboard: ClipboardService {
        appState.clipboard
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        AppearanceMode.saved.apply()
        DockVisibility.apply()
        NSApp.mainMenu = mainMenu.make(appWideTarget: windowController, updater: updater)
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
        appState.session.onOpened = { [weak self] in
            self?.startCommandLineServer(globalAccess)
        }
        if appState.session.vault != nil {
            startCommandLineServer(globalAccess)
        }
    }

    private func startCommandLineServer(_ globalAccess: GlobalAccessController) {
        guard cliServer == nil else { return }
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
            enabled: appState.security.showsLibrary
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
