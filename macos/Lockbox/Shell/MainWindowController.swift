import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

final class MainWindowController: NSWindowController {
    private static let backupFileExtension = "lockboxbackup"
    private static let backupContentTypes = [UTType(filenameExtension: backupFileExtension)].compactMap { $0 }

    let appState: AppState
    weak var searchItem: NSSearchToolbarItem?
    private let autoLock = AutoLockController()
    private var sheetController: NSViewController?
    private var cancellables: Set<AnyCancellable> = []
    private lazy var toast = ToastPresenter(window: window)
    private lazy var quickOpenPanel = QuickOpenPanelController(appState: appState, parentWindow: window)
    private lazy var settings = SettingsWindowController(appState: appState) { [weak self] in
        self?.bringToFront()
    }
    private lazy var authController = NSHostingController(
        rootView: AuthView(appState: appState, security: appState.security)
    )
    private lazy var onboardingController = NSHostingController(
        rootView: OnboardingView(appState: appState, security: appState.security)
    )
    private lazy var workspaceController = WorkspaceSplitController(appState: appState)
    private lazy var workspaceToolbar = makeToolbar()

    init(appState: AppState) {
        self.appState = appState
        let window = NSWindow(
            contentRect: NSRect(x: 200, y: 180, width: 1100, height: 680),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = AppInfo.name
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
        appState.security.stageChanged
            .sink { [weak self] stage in
                self?.apply(stage)
            }
            .store(in: &cancellables)
        appState.security.$onboarding
            .map { $0 == nil }
            .removeDuplicates()
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                apply(appState.security.stage)
            }
            .store(in: &cancellables)
        Publishers.CombineLatest(appState.editor.$draft, appState.library.$selected)
            .sink { [weak self] draft, selected in
                self?.syncWindowTitle(draft: draft, selected: selected)
            }
            .store(in: &cancellables)
        appState.library.$searchQuery
            .sink { [weak self] query in
                guard let field = self?.searchItem?.searchField, field.stringValue != query else { return }
                field.stringValue = query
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
            .sink { [weak self] value in
                self?.toast.show(value)
            }
            .store(in: &cancellables)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func start(showWindow: Bool) {
        appState.bootstrap()
        apply(appState.security.stage)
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
        quickOpenPanel.dismiss()
        dismissSheet()
        if stage != .unlocked {
            window.sheets.forEach(window.endSheet)
            window.childWindows?.forEach { $0.close() }
        }
        let target = contentController(for: stage)
        if window.contentViewController !== target {
            let frame = window.frame
            window.contentViewController = target
            window.setFrame(frame, display: false)
            target.view.alphaValue = 0
            DispatchQueue.main.async {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = Motion.fadeDuration
                    context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    target.view.animator().alphaValue = 1
                }
            }
        }
        if target !== workspaceController {
            window.toolbar = nil
        } else if window.toolbar == nil {
            window.toolbar = workspaceToolbar
        }
        if stage == .unlocked {
            autoLock.arm()
        } else {
            autoLock.disarm()
            settings.close()
        }
        syncWindowTitle(draft: appState.editor.draft, selected: appState.library.selected)
        presentSheet(appState.security.activeSheet)
    }

    private func contentController(for stage: VaultStage) -> NSViewController {
        switch stage {
        case .setup:
            onboardingController
        case .locked:
            authController
        case .unlocked:
            appState.security.onboarding == nil ? workspaceController : onboardingController
        }
    }

    private func syncWindowTitle(draft: Draft, selected: Secret?) {
        let name = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        window?.title = name.isEmpty ? AppInfo.name : name
        window?.isDocumentEdited = appState.editor.isNew || draft.isDirty(against: selected)
    }

    private func presentSheet(_ sheet: SecuritySheet?) {
        guard let sheet else {
            dismissSheet()
            return
        }
        quickOpenPanel.dismiss()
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
        guard let sheetController else { return }
        sheetController.presentingViewController?.dismiss(sheetController)
        self.sheetController = nil
    }

    private var isMainContentFrontmost: Bool {
        sheetController == nil && !quickOpenPanel.isPresented && window?.attachedSheet == nil
    }

    @objc func lockVault(_ sender: Any?) {
        appState.lock()
    }

    @objc func newSecret(_ sender: Any?) {
        bringToFront()
        appState.newSecret()
    }

    @objc func newFromTemplate(_ sender: NSMenuItem) {
        guard SecretType.allCases.indices.contains(sender.tag) else { return }
        bringToFront()
        appState.newSecret(type: SecretType.allCases[sender.tag])
    }

    @objc func duplicateSecret(_ sender: Any?) {
        appState.duplicate()
    }

    @objc func showHistory(_ sender: Any?) {
        appState.editor.showingHistory = true
    }

    @objc func saveSecret(_ sender: Any?) {
        appState.saveCurrentDraft()
    }

    @objc func deleteSecret(_ sender: Any?) {
        appState.deleteSelected()
    }

    @objc func toggleFavorite(_ sender: Any?) {
        guard let id = appState.library.selectedId else { return }
        appState.library.toggleFavorite(id)
    }

    @objc func toggleArchived(_ sender: Any?) {
        if appState.library.selected?.isArchived == true {
            appState.unarchiveSecret()
        } else {
            appState.archiveSecret()
        }
    }

    @objc func emptyTrash(_ sender: Any?) {
        appState.emptyTrash()
    }

    @objc func pasteEnv(_ sender: Any?) {
        appState.editor.showingPaste = true
    }

    @objc func addField(_ sender: Any?) {
        appState.editor.addField()
    }

    @objc func moveFieldUp(_ sender: Any?) {
        appState.editor.moveFocusedField(by: -1)
    }

    @objc func moveFieldDown(_ sender: Any?) {
        appState.editor.moveFocusedField(by: 1)
    }

    @objc func copyAll(_ sender: Any?) {
        appState.copyAll()
    }

    @objc func copy(_ sender: Any?) {
        guard isMainContentFrontmost else { return }
        appState.copyPrimary()
    }

    @objc func copyTOTP(_ sender: Any?) {
        guard isMainContentFrontmost else { return }
        appState.copyTOTP()
    }

    @objc func focusSearch(_ sender: Any?) {
        searchItem?.beginSearchInteraction()
    }

    @objc func quickOpen(_ sender: Any?) {
        guard appState.security.showsLibrary, sheetController == nil else { return }
        bringToFront()
        quickOpenPanel.present()
    }

    @objc func backupVault(_ sender: Any?) {
        let panel = NSSavePanel()
        let today = Date().formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
        panel.nameFieldStringValue = "Lockbox-Backup-\(today).\(Self.backupFileExtension)"
        panel.allowedContentTypes = Self.backupContentTypes
        guard panel.runModal() == .OK, let url = panel.url else { return }
        appState.exportBackup(to: url)
    }

    @objc func restoreVault(_ sender: Any?) {
        guard appState.security.stage != .unlocked else {
            MacAlerts.info(title: String(localized: "Lock the vault first to restore from a backup."))
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = Self.backupContentTypes
        guard panel.runModal() == .OK, let url = panel.url else { return }
        appState.restoreBackup(from: url)
    }

    @objc func openSettings(_ sender: Any?) {
        settings.show()
    }

    @objc func setUpCommandLine(_ sender: Any?) {
        settings.show(.security)
    }
}

extension MainWindowController: NSMenuItemValidation {
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        let unlocked = appState.security.showsLibrary
        let selected = appState.library.selected
        let hasSelection = selected != nil
        switch menuItem.action {
        case #selector(newSecret(_:)), #selector(newFromTemplate(_:)), #selector(focusSearch(_:)),
             #selector(backupVault(_:)):
            return unlocked
        case #selector(lockVault(_:)):
            return appState.security.stage == .unlocked && !appState.isBusy
        case #selector(quickOpen(_:)):
            return unlocked && appState.security.activeSheet == nil
        case #selector(saveSecret(_:)):
            return unlocked && appState.editor.canSave
        case #selector(deleteSecret(_:)):
            menuItem.title = selected?.isTrashed == true
                ? String(localized: "Delete Forever…")
                : String(localized: "Move to Trash")
            return unlocked && hasSelection && !(NSApp.keyWindow?.firstResponder is NSTextView)
        case #selector(duplicateSecret(_:)):
            return unlocked && hasSelection
        case #selector(showHistory(_:)):
            return unlocked && selected?.isTrashed == false && isMainContentFrontmost
        case #selector(toggleFavorite(_:)):
            menuItem.title = selected.map { appState.library.favoriteActionTitle($0.id) }
                ?? String(localized: "Add to Favorites")
            return unlocked && selected?.isTrashed == false && selected?.isArchived == false
        case #selector(toggleArchived(_:)):
            menuItem.title = selected?.isArchived == true
                ? String(localized: "Unarchive")
                : String(localized: "Move to Archive")
            return unlocked && selected?.isTrashed == false
        case #selector(emptyTrash(_:)):
            return unlocked && !appState.library.visibleTrashIds.isEmpty
        case #selector(pasteEnv(_:)), #selector(addField(_:)):
            return appState.editor.canEditFields && isMainContentFrontmost
        case #selector(moveFieldUp(_:)):
            return appState.editor.canMoveFocusedField(by: -1) && isMainContentFrontmost
        case #selector(moveFieldDown(_:)):
            return appState.editor.canMoveFocusedField(by: 1) && isMainContentFrontmost
        case #selector(restoreVault(_:)):
            return !appState.isBusy
        case #selector(copyAll(_:)):
            return unlocked && appState.editor.canCopyAll
        case #selector(copy(_:)):
            let label = isMainContentFrontmost ? appState.primaryCopyLabel : nil
            menuItem.title = label.map { String(localized: "Copy \($0)") } ?? String(localized: "Copy")
            return label != nil
        case #selector(copyTOTP(_:)):
            return unlocked && appState.selectedTOTPConfig != nil && isMainContentFrontmost
        default:
            return true
        }
    }
}
