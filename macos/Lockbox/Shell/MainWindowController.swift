import AppKit
import Combine
import SwiftUI

extension NSToolbarItem.Identifier {
    static let newSecret = NSToolbarItem.Identifier("newSecret")
    static let lockVault = NSToolbarItem.Identifier("lockVault")
    static let search = NSToolbarItem.Identifier("search")
}

final class MainWindowController: NSWindowController {
    private let appState: AppState
    private let autoLock = AutoLockController()
    private var settingsWindow: NSWindow?
    private weak var searchItem: NSSearchToolbarItem?
    private var sheetController: NSViewController?
    private var palettePanel: KeyablePanel?
    private var toastView: NSView?
    private var cancellables: Set<AnyCancellable> = []
    private lazy var authController = NSHostingController(
        rootView: AuthView(appState: appState, security: appState.security)
    )
    private lazy var workspaceController = WorkspaceSplitController(appState: appState)

    init(appState: AppState) {
        self.appState = appState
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
        super.init(window: window)

        autoLock.onLockRequested = { [weak self] reason in
            self?.appState.forceLock(reason: reason)
        }
        appState.security.onStageChange = { [weak self] stage in
            self?.apply(stage)
        }
        appState.editor.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.syncWindowTitle()
            }
            .store(in: &cancellables)
        appState.security.$activeSheet
            .receive(on: DispatchQueue.main)
            .sink { [weak self] sheet in
                self?.presentSheet(sheet)
            }
            .store(in: &cancellables)
        appState.clipboard.$toast
            .receive(on: DispatchQueue.main)
            .sink { [weak self] toast in
                self?.showToast(toast)
            }
            .store(in: &cancellables)
    }

    private func showToast(_ toast: ClipboardService.Toast?) {
        if let toastView {
            self.toastView = nil
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.22
                toastView.animator().alphaValue = 0
            }, completionHandler: {
                toastView.removeFromSuperview()
            })
        }
        guard let toast, let contentView = window?.contentView, window?.isVisible == true
        else { return }
        let hosting = NSHostingView(rootView: CopyToastView(toast: toast))
        hosting.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            hosting.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -18),
        ])
        hosting.alphaValue = 0
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            hosting.animator().alphaValue = 1
        }
        toastView = hosting
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func start(showWindow: Bool = true) {
        appState.bootstrap()
        apply(appState.security.stage)
        syncWindowTitle()
        window?.center()
        window?.setFrameAutosaveName("LockboxMain")
        guard showWindow else { return }
        self.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func bringToFront() {
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func apply(_ stage: VaultStage) {
        guard let window else { return }
        dismissPalette()
        dismissSheet()
        let target: NSViewController = stage == .unlocked ? workspaceController : authController
        if window.contentViewController !== target {
            let frame = window.frame
            window.contentViewController = target
            window.setFrame(frame, display: true)
            target.view.alphaValue = 0
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.22
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                target.view.animator().alphaValue = 1
            }
        }
        if stage == .unlocked {
            if window.toolbar == nil {
                window.toolbar = makeToolbar()
            }
            autoLock.arm()
        } else {
            window.toolbar = nil
            autoLock.disarm()
            settingsWindow?.close()
        }
        syncWindowTitle()
        presentSheet(appState.security.activeSheet)
    }

    private func syncWindowTitle() {
        let name = appState.editor.draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        window?.title = name.isEmpty ? "Lockbox" : name
        window?.isDocumentEdited = appState.editor.isDirty
    }

    private func presentSheet(_ sheet: SecuritySheet?) {
        guard let sheet else {
            dismissSheet()
            return
        }
        dismissPalette()
        if let sheetController {
            if let hosting = sheetController as? NSHostingController<SecuritySheetView>,
               hosting.rootView.sheet == sheet
            {
                return
            }
            dismissSheet()
        }
        let hosting = NSHostingController(
            rootView: SecuritySheetView(
                sheet: sheet,
                appState: appState,
                security: appState.security
            )
        )
        hosting.sizingOptions = .preferredContentSize
        contentViewController?.presentAsSheet(hosting)
        sheetController = hosting
    }

    private func dismissSheet() {
        dismiss(&sheetController)
    }

    private func dismiss(_ controller: inout NSViewController?) {
        guard let target = controller else { return }
        target.presentingViewController?.dismiss(target)
        controller = nil
    }

    // MARK: - Actions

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

    @IBAction func showHistory(_ sender: Any?) {
        appState.editor.showingHistory = true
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

    private var canCopyFromList: Bool {
        sheetController == nil && palettePanel == nil && window?.attachedSheet == nil
    }

    @objc func copy(_ sender: Any?) {
        guard canCopyFromList else { return }
        appState.copyPrimary()
    }

    @IBAction func copyTOTP(_ sender: Any?) {
        guard canCopyFromList else { return }
        appState.copyTOTP()
    }

    @IBAction func focusSearch(_ sender: Any?) {
        searchItem?.beginSearchInteraction()
    }

    @IBAction func quickOpen(_ sender: Any?) {
        guard appState.security.stage == .unlocked, palettePanel == nil,
              sheetController == nil else { return }
        let hosting = NSHostingController(
            rootView: QuickOpenView(
                library: appState.library,
                onSelect: { [weak self] id in
                    guard let self else { return }
                    self.dismissPalette()
                    self.appState.revealAndSelect(id)
                    self.searchItem?.searchField.stringValue = self.appState.library.searchQuery
                },
                onCreate: { [weak self] title in
                    self?.dismissPalette()
                    self?.appState.newSecret(title: title)
                },
                onDismiss: { [weak self] in
                    self?.dismissPalette()
                }
            )
        )
        hosting.sizingOptions = .preferredContentSize
        let panel = KeyablePanel(
            contentRect: .zero,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        panel.contentViewController = hosting
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = .fullScreenAuxiliary
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.onCancel = { [weak self] in self?.dismissPalette() }
        panel.layoutIfNeeded()
        positionPalette(panel)
        panel.makeKeyAndOrderFront(nil)
        palettePanel = panel
    }

    private func positionPalette(_ panel: NSWindow) {
        guard let frame = window?.frame else { return }
        panel.setFrameOrigin(NSPoint(
            x: frame.midX - panel.frame.width / 2,
            y: frame.maxY - frame.height / 6 - panel.frame.height
        ))
    }

    private func dismissPalette() {
        guard let panel = palettePanel else { return }
        palettePanel = nil
        panel.orderOut(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    @IBAction func backupVault(_ sender: Any?) {
        let panel = NSSavePanel()
        let stamp = ISO8601DateFormatter.string(
            from: Date(),
            timeZone: .current,
            formatOptions: [.withFullDate]
        )
        panel.nameFieldStringValue = "Lockbox-Backup-\(stamp).lockboxbackup"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        appState.exportBackup(to: url)
    }

    @IBAction func restoreVault(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        appState.restoreBackup(from: url)
    }

    @IBAction func openSettings(_ sender: Any?) {
        if settingsWindow == nil {
            settingsWindow = makeSettingsWindow()
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func makeSettingsWindow() -> NSWindow {
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar

        func tab(_ label: String, symbol: String, root: some View) -> NSTabViewItem {
            let item = NSTabViewItem(viewController: NSHostingController(rootView: root))
            item.label = label
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            return item
        }

        tabs.addTabViewItem(tab(
            String(localized: "General"),
            symbol: "gearshape",
            root: GeneralSettingsView()
        ))
        tabs.addTabViewItem(tab(
            String(localized: "Security"),
            symbol: "lock.shield",
            root: SecuritySettingsView(
                appState: appState,
                security: appState.security
            ) { [weak self] action in
                self?.handleSettingsAction(action)
            }
        ))

        let window = NSWindow(contentViewController: tabs)
        window.title = String(localized: "Settings")
        window.styleMask = [.titled, .closable]
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        window.center()
        return window
    }

    @objc private func searchChanged(_ sender: Any?) {
        appState.library.searchQuery = (sender as? NSSearchField)?.stringValue ?? ""
    }

    private func handleSettingsAction(_ action: SettingsAction) {
        settingsWindow?.close()
        bringToFront()
        switch action {
        case .changePassword:
            appState.errorMessage = nil
            appState.security.activeSheet = .changePassword
        case .regenerateRecovery:
            if !appState.security.hasRecovery || MacAlerts.confirmRegenerateRecovery() {
                appState.security.generateRecoveryCode()
            }
        }
    }

    // MARK: - Toolbar

    static func templateMenu() -> NSMenu {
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

extension MainWindowController: NSWindowDelegate {
    func windowDidResignKey(_ notification: Notification) {
        guard notification.object as? NSWindow === palettePanel else { return }
        dismissPalette()
    }

    func windowDidResize(_ notification: Notification) {
        guard let panel = palettePanel, notification.object as? NSWindow === panel else { return }
        positionPalette(panel)
    }
}

extension MainWindowController: NSToolbarDelegate {
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.toggleSidebar, .newSecret, .flexibleSpace, .search, .lockVault]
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
            item.image = NSImage(systemSymbolName: "plus", accessibilityDescription: String(localized: "New Secret"))
            item.label = String(localized: "New Secret")
            item.toolTip = String(localized: "New Secret")
            item.isBordered = true
            item.showsIndicator = false
            item.menu = Self.templateMenu()
            return item
        case .lockVault:
            return makeItem(identifier, symbol: "lock.fill", label: String(localized: "Lock Vault"), action: #selector(lockVault(_:)))
        case .search:
            let item = NSSearchToolbarItem(itemIdentifier: identifier)
            item.label = String(localized: "Search")
            item.preferredWidthForSearchField = 190
            item.searchField.placeholderString = String(localized: "Search")
            item.searchField.sendsSearchStringImmediately = true
            item.searchField.sendsWholeSearchString = false
            item.searchField.target = self
            item.searchField.action = #selector(searchChanged(_:))
            item.searchField.delegate = self
            item.searchField.stringValue = appState.library.searchQuery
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

extension MainWindowController: NSSearchFieldDelegate {
    func control(
        _ control: NSControl,
        textView: NSTextView,
        doCommandBy commandSelector: Selector
    ) -> Bool {
        guard control === searchItem?.searchField else { return false }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            guard control.stringValue.isEmpty else { return false }
            window?.makeFirstResponder(nil)
            return true
        }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            guard let first = appState.library.visibleSecrets.first else { return true }
            appState.requestSelect(first.id)
            window?.makeFirstResponder(nil)
            return true
        }
        return false
    }
}

extension MainWindowController: NSMenuItemValidation {
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        let unlocked = appState.security.stage == .unlocked
        let hasSelection = appState.library.selectedId != nil
        switch menuItem.action {
        case #selector(newSecret(_:)), #selector(newFromTemplate(_:)), #selector(focusSearch(_:)),
             #selector(lockVault(_:)), #selector(backupVault(_:)):
            return unlocked
        case #selector(quickOpen(_:)):
            return unlocked && appState.security.activeSheet == nil
        case #selector(saveSecret(_:)):
            return unlocked
                && hasSelection
                && appState.editor.isDirty
                && !appState.editor.draft.title.trimmingCharacters(in: .whitespaces).isEmpty
        case #selector(deleteSecret(_:)):
            menuItem.title = appState.library.selected?.deletedAt != nil
                ? String(localized: "Delete Forever…")
                : String(localized: "Move to Trash")
            return unlocked && hasSelection
        case #selector(duplicateSecret(_:)):
            return unlocked && hasSelection
        case #selector(showHistory(_:)):
            return unlocked
                && hasSelection
                && appState.library.selected?.deletedAt == nil
                && canCopyFromList
        case #selector(restoreVault(_:)):
            return !unlocked && !appState.isBusy
        case #selector(copyAll(_:)):
            return unlocked && appState.editor.canCopyAll
        case #selector(copy(_:)):
            let label = canCopyFromList ? appState.primaryCopyLabel : nil
            menuItem.title = label.map { String(localized: "Copy \($0)") } ?? String(localized: "Copy")
            return label != nil
        case #selector(copyTOTP(_:)):
            return unlocked && appState.selectedTOTPConfig != nil && canCopyFromList
        default:
            return true
        }
    }
}
