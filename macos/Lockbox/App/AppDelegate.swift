import AppKit
import Combine
import SwiftUI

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

extension NSToolbarItem.Identifier {
    static let newSecret = NSToolbarItem.Identifier("newSecret")
    static let lockVault = NSToolbarItem.Identifier("lockVault")
    static let search = NSToolbarItem.Identifier("search")
    static let settings = NSToolbarItem.Identifier("settings")
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let appState = AppState()
    private var window: NSWindow?
    private var settingsWindow: NSWindow?
    private weak var searchItem: NSSearchToolbarItem?
    private var chromeCancellable: AnyCancellable?
    private let autoLock = AutoLockController()
    private lazy var authController = NSHostingController(rootView: AuthView(appState: appState))
    private lazy var workspaceController = WorkspaceSplitController(appState: appState)

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        AppearanceMode.saved.apply()
        NSApp.mainMenu = makeMainMenu()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)

        let window = NSWindow(
            contentRect: NSRect(x: 200, y: 180, width: 1100, height: 680),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Lockbox"
        window.titleVisibility = .hidden
        window.minSize = NSSize(width: 820, height: 520)
        window.isReleasedWhenClosed = false
        window.toolbarStyle = .unified
        window.titlebarSeparatorStyle = .automatic
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenPrimary]
        self.window = window

        appState.onStageChange = { [weak self] stage in
            self?.apply(stage)
        }
        autoLock.onLockRequested = { [weak self] reason in
            self?.appState.forceLock(reason: reason)
        }
        chromeCancellable = appState.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.syncWindowTitle() }
        }
        appState.bootstrap()
        apply(appState.stage)
        syncWindowTitle()

        window.center()
        window.setFrameAutosaveName("LockboxMain")
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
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

    private func apply(_ stage: AppState.Stage) {
        guard let window else { return }
        let target: NSViewController = stage == .unlocked ? workspaceController : authController
        if window.contentViewController !== target {
            let frame = window.frame
            window.contentViewController = target
            window.setFrame(frame, display: true)
        }
        if stage == .unlocked {
            if window.toolbar == nil {
                window.toolbar = makeToolbar()
            }
            autoLock.arm()
        } else {
            searchItem?.searchField.stringValue = ""
            window.toolbar = nil
            autoLock.disarm()
            settingsWindow?.close()
        }
        syncWindowTitle()
    }

    private func syncWindowTitle() {
        let name = appState.draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        window?.title = name.isEmpty ? "Lockbox" : name
    }

    @IBAction func lockVault(_ sender: Any?) {
        appState.lock()
    }

    @IBAction func newSecret(_ sender: Any?) {
        appState.newSecret()
    }

    @objc func newFromTemplate(_ sender: NSMenuItem) {
        guard sender.tag >= 0, sender.tag < SecretType.all.count else { return }
        appState.newSecret(type: SecretType.all[sender.tag])
    }

    @IBAction func duplicateSecret(_ sender: Any?) {
        appState.duplicate()
    }

    @IBAction func saveSecret(_ sender: Any?) {
        appState.saveCurrentDraft()
    }

    @IBAction func deleteSecret(_ sender: Any?) {
        appState.deleteSelected()
    }

    @IBAction func copyAll(_ sender: Any?) {
        appState.copyAll()
    }

    @IBAction func focusSearch(_ sender: Any?) {
        searchItem?.beginSearchInteraction()
    }

    @IBAction func openSettings(_ sender: Any?) {
        if settingsWindow == nil {
            let view = SettingsView(appState: appState) { [weak self] action in
                self?.handleSettingsAction(action)
            }
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = "Settings"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func handleSettingsAction(_ action: SettingsAction) {
        settingsWindow?.close()
        window?.makeKeyAndOrderFront(nil)
        switch action {
        case .changePassword:
            appState.errorMessage = nil
            appState.activeSheet = .changePassword
        case .regenerateRecovery:
            if !appState.hasRecovery || MacAlerts.confirmRegenerateRecovery() {
                appState.generateRecoveryCode()
            }
        }
    }

    @objc private func searchChanged(_ sender: Any?) {
        appState.searchQuery = (sender as? NSSearchField)?.stringValue ?? ""
    }

    private func makeMainMenu() -> NSMenu {
        let menu = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(
            withTitle: "About Lockbox",
            action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
            keyEquivalent: ""
        )
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Settings…", action: #selector(openSettings(_:)), keyEquivalent: ",")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Lock Vault", action: #selector(lockVault(_:)), keyEquivalent: "l")
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: "Quit Lockbox",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        appItem.submenu = appMenu
        menu.addItem(appItem)

        let fileItem = NSMenuItem()
        let fileMenu = NSMenu(title: "File")
        fileMenu.addItem(withTitle: "New Secret", action: #selector(newSecret(_:)), keyEquivalent: "n")
        let templateItem = NSMenuItem(title: "New From Template", action: nil, keyEquivalent: "")
        templateItem.submenu = makeTemplateMenu()
        fileMenu.addItem(templateItem)
        fileMenu.addItem(withTitle: "Duplicate", action: #selector(duplicateSecret(_:)), keyEquivalent: "d")
        fileMenu.addItem(withTitle: "Save", action: #selector(saveSecret(_:)), keyEquivalent: "s")
        fileMenu.addItem(.separator())
        let deleteItem = NSMenuItem(
            title: "Delete Secret…",
            action: #selector(deleteSecret(_:)),
            keyEquivalent: String(UnicodeScalar(8)!)
        )
        deleteItem.keyEquivalentModifierMask = [.command]
        fileMenu.addItem(deleteItem)
        fileItem.submenu = fileMenu
        menu.addItem(fileItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let copyAll = NSMenuItem(
            title: "Copy All",
            action: #selector(copyAll(_:)),
            keyEquivalent: "c"
        )
        copyAll.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(copyAll)
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Find", action: #selector(focusSearch(_:)), keyEquivalent: "f")
        editItem.submenu = editMenu
        menu.addItem(editItem)

        let viewItem = NSMenuItem()
        let viewMenu = NSMenu(title: "View")
        let toggleSidebar = NSMenuItem(
            title: "Toggle Sidebar",
            action: #selector(NSSplitViewController.toggleSidebar(_:)),
            keyEquivalent: "s"
        )
        toggleSidebar.keyEquivalentModifierMask = [.command, .control]
        viewMenu.addItem(toggleSidebar)
        viewItem.submenu = viewMenu
        menu.addItem(viewItem)

        return menu
    }

    private func makeTemplateMenu() -> NSMenu {
        let menu = NSMenu()
        for (index, type) in SecretType.all.enumerated() {
            let item = NSMenuItem(
                title: type.singular,
                action: #selector(newFromTemplate(_:)),
                keyEquivalent: ""
            )
            item.tag = index
            menu.addItem(item)
        }
        return menu
    }

    private func makeToolbar() -> NSToolbar {
        let toolbar = NSToolbar(identifier: "LockboxToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        return toolbar
    }
}

extension AppDelegate: NSToolbarDelegate {
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.toggleSidebar, .flexibleSpace, .newSecret, .search, .lockVault, .settings]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(
        _ toolbar: NSToolbar,
        itemForItemIdentifier identifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar: Bool
    ) -> NSToolbarItem? {
        switch identifier {
        case .newSecret:
            let item = NSMenuToolbarItem(itemIdentifier: identifier)
            item.image = NSImage(systemSymbolName: "plus", accessibilityDescription: "New Secret")
            item.label = "New Secret"
            item.toolTip = "New Secret"
            item.isBordered = true
            item.showsIndicator = false
            item.menu = makeTemplateMenu()
            return item
        case .lockVault:
            return makeItem(identifier, symbol: "lock.fill", label: "Lock Vault", action: #selector(lockVault(_:)))
        case .settings:
            return makeItem(identifier, symbol: "gearshape", label: "Settings", action: #selector(openSettings(_:)))
        case .search:
            let item = NSSearchToolbarItem(itemIdentifier: identifier)
            item.label = "Search"
            item.preferredWidthForSearchField = 190
            item.searchField.placeholderString = "Search"
            item.searchField.sendsSearchStringImmediately = true
            item.searchField.sendsWholeSearchString = false
            item.searchField.target = self
            item.searchField.action = #selector(searchChanged(_:))
            searchItem = item
            return item
        default:
            return nil
        }
    }

    private func makeItem(
        _ identifier: NSToolbarItem.Identifier,
        symbol: String,
        label: String,
        action: Selector
    ) -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: identifier)
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        item.label = label
        item.paletteLabel = label
        item.toolTip = label
        item.isBordered = true
        item.target = self
        item.action = action
        return item
    }
}

extension AppDelegate: NSMenuItemValidation {
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(newSecret(_:)), #selector(newFromTemplate(_:)), #selector(focusSearch(_:)):
            return appState.stage == .unlocked
        case #selector(lockVault(_:)):
            return appState.stage == .unlocked
        case #selector(saveSecret(_:)), #selector(deleteSecret(_:)), #selector(duplicateSecret(_:)):
            return appState.stage == .unlocked && appState.selectedId != nil
        case #selector(copyAll(_:)):
            return appState.stage == .unlocked && appState.canCopyAll
        default:
            return true
        }
    }
}
