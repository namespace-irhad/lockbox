import AppKit

private var retainedDelegate: AppDelegate?

@main
enum LockboxMain {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let delegate = AppDelegate()
        retainedDelegate = delegate
        app.delegate = delegate
        app.run()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let appState = AppState()
    private var windowController: MainWindowController?
    private var statusItemController: StatusItemController?
    private var globalAccessController: GlobalAccessController?
    private var cliServer: CLIServer?

    func applicationWillFinishLaunching(_ notification: Notification) {
        AppearanceMode.saved.apply()
        DockVisibility.apply()
        NSApp.mainMenu = makeMainMenu()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let controller = MainWindowController(appState: appState)
        windowController = controller
        controller.start(showWindow: !LoginLaunch.wasLaunchedAtLogin)
        statusItemController = StatusItemController(appState: appState) { [weak self] in
            self?.windowController?.bringToFront()
        }
        globalAccessController = GlobalAccessController(appState: appState) { [weak self] in
            self?.windowController?.bringToFront()
        }
        cliServer = CLIServer(appState: appState)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        windowController?.bringToFront()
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
        appState.handleTermination()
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
        windowController?.bringToFront()
        appState.newSecret()
    }

    @objc private func dockLockVault() {
        NSApp.activate(ignoringOtherApps: true)
        appState.lock()
    }

    private func makeMainMenu() -> NSMenu {
        let menu = NSMenu()
        for submenu in [appMenu(), fileMenu(), editMenu(), viewMenu()] {
            let item = NSMenuItem()
            item.submenu = submenu
            menu.addItem(item)
        }
        return menu
    }

    private func appMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(
            withTitle: String(localized: "About Lockbox"),
            action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
            keyEquivalent: ""
        )
        menu.addItem(.separator())
        menu.addItem(
            withTitle: String(localized: "Settings…"),
            action: #selector(MainWindowController.openSettings(_:)),
            keyEquivalent: ","
        )
        menu.addItem(.separator())
        menu.addItem(
            withTitle: String(localized: "Lock Vault"),
            action: #selector(MainWindowController.lockVault(_:)),
            keyEquivalent: "l"
        )
        menu.addItem(.separator())
        menu.addItem(
            withTitle: String(localized: "Quit Lockbox"),
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        return menu
    }

    private func fileMenu() -> NSMenu {
        let menu = NSMenu(title: String(localized: "File"))
        menu.addItem(
            withTitle: String(localized: "New Secret"),
            action: #selector(MainWindowController.newSecret(_:)),
            keyEquivalent: "n"
        )
        let templateItem = NSMenuItem(title: String(localized: "New From Template"), action: nil, keyEquivalent: "")
        templateItem.submenu = MainWindowController.templateMenu()
        menu.addItem(templateItem)
        menu.addItem(
            withTitle: String(localized: "Duplicate"),
            action: #selector(MainWindowController.duplicateSecret(_:)),
            keyEquivalent: "d"
        )
        menu.addItem(
            withTitle: String(localized: "History…"),
            action: #selector(MainWindowController.showHistory(_:)),
            keyEquivalent: "y"
        )
        menu.addItem(
            withTitle: String(localized: "Save"),
            action: #selector(MainWindowController.saveSecret(_:)),
            keyEquivalent: "s"
        )
        menu.addItem(.separator())
        menu.addItem(
            withTitle: String(localized: "Back Up Vault…"),
            action: #selector(MainWindowController.backupVault(_:)),
            keyEquivalent: ""
        )
        menu.addItem(
            withTitle: String(localized: "Restore from Backup…"),
            action: #selector(MainWindowController.restoreVault(_:)),
            keyEquivalent: ""
        )
        menu.addItem(.separator())
        menu.addItem(
            String(localized: "Move to Trash"),
            action: #selector(MainWindowController.deleteSecret(_:)),
            key: String(UnicodeScalar(8)!),
            modifiers: [.command]
        )
        return menu
    }

    private func editMenu() -> NSMenu {
        let menu = NSMenu(title: String(localized: "Edit"))
        menu.delegate = self
        menu.addItem(withTitle: String(localized: "Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        menu.addItem(withTitle: String(localized: "Redo"), action: Selector(("redo:")), keyEquivalent: "Z")
        menu.addItem(.separator())
        menu.addItem(withTitle: String(localized: "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        menu.addItem(withTitle: String(localized: "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        menu.addItem(withTitle: String(localized: "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        menu.addItem(
            withTitle: String(localized: "Select All"),
            action: #selector(NSText.selectAll(_:)),
            keyEquivalent: "a"
        )
        menu.addItem(.separator())
        menu.addItem(
            String(localized: "Copy All"),
            action: #selector(MainWindowController.copyAll(_:)),
            key: "c",
            modifiers: [.command, .shift]
        )
        menu.addItem(
            String(localized: "Copy One-Time Code"),
            action: #selector(MainWindowController.copyTOTP(_:)),
            key: "c",
            modifiers: [.command, .option]
        )
        menu.addItem(.separator())
        menu.addItem(
            withTitle: String(localized: "Find"),
            action: #selector(MainWindowController.focusSearch(_:)),
            keyEquivalent: "f"
        )
        return menu
    }

    private func viewMenu() -> NSMenu {
        let menu = NSMenu(title: String(localized: "View"))
        menu.addItem(
            withTitle: String(localized: "Quick Open…"),
            action: #selector(MainWindowController.quickOpen(_:)),
            keyEquivalent: "k"
        )
        menu.addItem(.separator())
        menu.addItem(
            String(localized: "Toggle Sidebar"),
            action: #selector(NSSplitViewController.toggleSidebar(_:)),
            key: "s",
            modifiers: [.command, .control]
        )
        return menu
    }
}

extension AppDelegate: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.items.first { $0.action == #selector(NSText.copy(_:)) }?.title = String(localized: "Copy")
    }
}

private extension NSMenu {
    func addItem(
        _ title: String,
        action: Selector,
        key: String,
        modifiers: NSEvent.ModifierFlags
    ) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        addItem(item)
    }
}
