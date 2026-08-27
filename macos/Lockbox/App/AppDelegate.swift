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

    func applicationWillFinishLaunching(_ notification: Notification) {
        AppearanceMode.saved.apply()
        NSApp.mainMenu = makeMainMenu()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let controller = MainWindowController(appState: appState)
        windowController = controller
        controller.start()
        statusItemController = StatusItemController(appState: appState) { [weak self] in
            self?.windowController?.bringToFront()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        windowController?.bringToFront()
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        appState.confirmLeaveEditor() ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        appState.handleTermination()
    }

    private func makeMainMenu() -> NSMenu {
        let menu = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(
            withTitle: String(localized: "About Lockbox"),
            action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
            keyEquivalent: ""
        )
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: String(localized: "Settings…"),
            action: #selector(MainWindowController.openSettings(_:)),
            keyEquivalent: ","
        )
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: String(localized: "Lock Vault"),
            action: #selector(MainWindowController.lockVault(_:)),
            keyEquivalent: "l"
        )
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: String(localized: "Quit Lockbox"),
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        appItem.submenu = appMenu
        menu.addItem(appItem)

        let fileItem = NSMenuItem()
        let fileMenu = NSMenu(title: String(localized: "File"))
        fileMenu.addItem(
            withTitle: String(localized: "New Secret"),
            action: #selector(MainWindowController.newSecret(_:)),
            keyEquivalent: "n"
        )
        let templateItem = NSMenuItem(title: String(localized: "New From Template"), action: nil, keyEquivalent: "")
        templateItem.submenu = MainWindowController.templateMenu()
        fileMenu.addItem(templateItem)
        fileMenu.addItem(
            withTitle: String(localized: "Duplicate"),
            action: #selector(MainWindowController.duplicateSecret(_:)),
            keyEquivalent: "d"
        )
        fileMenu.addItem(
            withTitle: String(localized: "History…"),
            action: #selector(MainWindowController.showHistory(_:)),
            keyEquivalent: "y"
        )
        fileMenu.addItem(
            withTitle: String(localized: "Save"),
            action: #selector(MainWindowController.saveSecret(_:)),
            keyEquivalent: "s"
        )
        fileMenu.addItem(.separator())
        fileMenu.addItem(
            withTitle: String(localized: "Back Up Vault…"),
            action: #selector(MainWindowController.backupVault(_:)),
            keyEquivalent: ""
        )
        fileMenu.addItem(
            withTitle: String(localized: "Restore from Backup…"),
            action: #selector(MainWindowController.restoreVault(_:)),
            keyEquivalent: ""
        )
        fileMenu.addItem(.separator())
        let deleteItem = NSMenuItem(
            title: String(localized: "Move to Trash"),
            action: #selector(MainWindowController.deleteSecret(_:)),
            keyEquivalent: String(UnicodeScalar(8)!)
        )
        deleteItem.keyEquivalentModifierMask = [.command]
        fileMenu.addItem(deleteItem)
        fileItem.submenu = fileMenu
        menu.addItem(fileItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: String(localized: "Edit"))
        editMenu.addItem(withTitle: String(localized: "Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: String(localized: "Redo"), action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: String(localized: "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: String(localized: "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: String(localized: "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(
            withTitle: String(localized: "Select All"),
            action: #selector(NSText.selectAll(_:)),
            keyEquivalent: "a"
        )
        let copyAll = NSMenuItem(
            title: String(localized: "Copy All"),
            action: #selector(MainWindowController.copyAll(_:)),
            keyEquivalent: "c"
        )
        copyAll.keyEquivalentModifierMask = [.command, .shift]
        let copyTOTP = NSMenuItem(
            title: String(localized: "Copy One-Time Code"),
            action: #selector(MainWindowController.copyTOTP(_:)),
            keyEquivalent: "c"
        )
        copyTOTP.keyEquivalentModifierMask = [.command, .option]
        editMenu.addItem(.separator())
        editMenu.addItem(copyAll)
        editMenu.addItem(copyTOTP)
        editMenu.addItem(.separator())
        editMenu.addItem(
            withTitle: String(localized: "Find"),
            action: #selector(MainWindowController.focusSearch(_:)),
            keyEquivalent: "f"
        )
        editItem.submenu = editMenu
        menu.addItem(editItem)

        let viewItem = NSMenuItem()
        let viewMenu = NSMenu(title: String(localized: "View"))
        viewMenu.addItem(
            withTitle: String(localized: "Quick Open…"),
            action: #selector(MainWindowController.quickOpen(_:)),
            keyEquivalent: "k"
        )
        viewMenu.addItem(.separator())
        let toggleSidebar = NSMenuItem(
            title: String(localized: "Toggle Sidebar"),
            action: #selector(NSSplitViewController.toggleSidebar(_:)),
            keyEquivalent: "s"
        )
        toggleSidebar.keyEquivalentModifierMask = [.command, .control]
        viewMenu.addItem(toggleSidebar)
        viewItem.submenu = viewMenu
        menu.addItem(viewItem)

        return menu
    }
}
