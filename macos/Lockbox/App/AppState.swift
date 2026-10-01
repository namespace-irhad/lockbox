import AppKit
import Combine
import Foundation
import SwiftUI

final class AppState: ObservableObject {
    static let minimumPasswordLength = 15

    static var minimumPasswordMessage: String {
        String(localized: "Use at least \(minimumPasswordLength) characters.")
    }

    @Published var isBusy = false
    @Published var errorMessage: String?
    @Published private(set) var lockNotice: String?

    let clipboard = ClipboardService()
    let session = VaultSession()
    private(set) var vaultPath = ""
    private(set) var security: SecurityStore!
    private(set) var library: SecretLibraryStore!
    private(set) var editor: EditorStore!

    private var manualLockPending = false
    private var sheetShownAt: Date?
    private var sheetToRestoreAfterUnlock: SecuritySheet?
    private var cancellables: Set<AnyCancellable> = []

    init() {
        security = SecurityStore(appState: self)
        library = SecretLibraryStore(appState: self)
        editor = EditorStore(appState: self)
        session.onBusyChanged = { [weak self] busy in
            self?.isBusy = busy
        }
        session.onError = { [weak self] message in
            self?.errorMessage = message
        }
        session.onSettled = { [weak self] in
            self?.firePendingLock()
        }
        security.$activeSheet
            .sink { [weak self] sheet in
                self?.sheetShownAt = sheet == nil ? nil : Date()
            }
            .store(in: &cancellables)
        security.$stage
            .receive(on: DispatchQueue.main)
            .sink { [weak self] stage in
                guard stage == .unlocked else { return }
                self?.restoreSheetAfterUnlock()
            }
            .store(in: &cancellables)
    }

    func bootstrap() {
        do {
            try FileManager.default.createDirectory(
                at: AppPaths.supportDirectory,
                withIntermediateDirectories: true
            )
            vaultPath = AppPaths.vaultFile.path
            try session.open(path: vaultPath)
            try security.refreshStage()
        } catch {
            errorMessage = VaultSession.message(for: error)
        }
    }

    /// Returns false when the selection did not change (cancelled, failed save, failed fetch).
    @discardableResult
    func requestSelect(_ id: String?) -> Bool {
        if id == library.selectedId { return true }
        guard confirmLeaveEditor() else { return false }
        library.applySelect(id)
        return library.selectedId == id
    }

    func revealAndSelect(_ id: String) {
        library.reveal(id)
        requestSelect(id)
    }

    func newSecret(type: SecretType = .secureItem, title: String? = nil) {
        guard security.stage == .unlocked else { return }
        guard confirmLeaveEditor() else { return }
        let draft = SecretDraft(
            id: nil,
            title: title ?? type.defaultTitle,
            project: library.currentFolder ?? VaultLimits.defaultFolder,
            environment: .development,
            secretType: type,
            fields: type.starterFields,
            notes: "",
            url: "",
            expiresAt: nil
        )
        session.perform {
            let saved = try self.session.require().saveSecret(draft: draft)
            try self.library.reload()
            self.editor.focusTitleOnNextLoad = true
            self.library.reveal(saved.id)
            self.library.applySelect(saved.id)
        }
    }

    func duplicate(id: String? = nil) {
        guard let targetId = id ?? library.selectedId else { return }
        guard confirmLeaveEditor() else { return }
        session.perform {
            let source = try self.session.require().getSecret(id: targetId)
            let draft = source.makeDraft(
                id: nil,
                title: String(localized: "\(source.title) copy")
            )
            let saved = try self.session.require().saveSecret(draft: draft)
            try self.library.reload()
            self.library.reveal(saved.id)
            self.library.applySelect(saved.id)
        }
    }

    @discardableResult
    func saveCurrentDraft() -> Bool {
        guard let id = library.selectedId else { return false }
        let title = editor.draft.title.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else {
            errorMessage = String(localized: "Give the secret a name before saving.")
            return false
        }
        guard editor.canSave else { return false }
        editor.draft.title = title
        var saved = false
        session.perform {
            let secret = try self.session.require()
                .saveSecret(draft: self.editor.draft.toSecretDraft(id: id))
            self.library.syncEditor(to: secret)
            try self.library.reload()
            saved = true
        }
        return saved
    }

    func deleteSelected() {
        guard let selected = library.selected else { return }
        let id = selected.id
        if selected.deletedAt != nil, !MacAlerts.confirmDeleteForever(name: selected.title) {
            return
        }
        session.perform {
            if selected.deletedAt == nil {
                try self.session.require().deleteSecret(id: id)
            } else {
                try self.session.require().deleteForever(id: id)
            }
            self.library.clearSelection()
            try self.library.reload()
        }
    }

    private func mutateSecret(
        _ id: String?,
        confirmLeave: Bool,
        _ op: @escaping (Vault, String) throws -> Void
    ) {
        guard let targetId = id ?? library.selectedId else { return }
        if confirmLeave, !confirmLeaveEditor() { return }
        session.perform {
            try op(self.session.require(), targetId)
            try self.library.reload()
            if targetId == self.library.selectedId, self.editor.isDirty {
                self.library.applySelect(targetId)
            }
        }
    }

    func archiveSecret(id: String? = nil) {
        mutateSecret(id, confirmLeave: true) { vault, targetId in
            try vault.archiveSecret(id: targetId)
        }
    }

    func unarchiveSecret(id: String? = nil) {
        mutateSecret(id, confirmLeave: true) { vault, targetId in
            try vault.unarchiveSecret(id: targetId)
        }
    }

    func restoreFromTrash(id: String? = nil) {
        mutateSecret(id, confirmLeave: false) { vault, targetId in
            try vault.restoreSecret(id: targetId)
        }
    }

    func deleteForever(id: String) {
        guard let summary = library.trashed.first(where: { $0.id == id }) else { return }
        guard MacAlerts.confirmDeleteForever(name: summary.title) else { return }
        session.perform {
            try self.session.require().deleteForever(id: id)
            if id == self.library.selectedId {
                self.library.clearSelection()
            }
            try self.library.reload()
        }
    }

    func restoreVersion(_ version: UInt32) {
        guard let id = library.selectedId else { return }
        guard confirmLeaveEditor() else { return }
        editor.showingHistory = false
        session.perform {
            let secret = try self.session.require().restoreVersion(id: id, version: version)
            self.library.syncEditor(to: secret)
            try self.library.reload()
        }
    }

    func emptyTrash() {
        let count = library.trashed.count
        guard count > 0, MacAlerts.confirmEmptyTrash(count: count) else { return }
        session.perform {
            _ = try self.session.require().emptyTrash()
            if let selectedId = self.library.selectedId,
               self.library.trashed.contains(where: { $0.id == selectedId })
            {
                self.library.clearSelection()
            }
            try self.library.reload()
        }
    }

    func discardChanges() {
        guard let secret = library.selected else { return }
        library.syncEditor(to: secret)
    }

    func confirmLeaveEditor() -> Bool {
        guard editor.isDirty else { return true }
        switch MacAlerts.unsaved(name: editor.draft.title) {
        case .save:
            return saveCurrentDraft()
        case .discard:
            return true
        case .cancel:
            return false
        }
    }

    // MARK: - Locking

    func lock() {
        if isBusy {
            manualLockPending = true
            return
        }
        guard confirmLeaveEditor() else { return }
        performLock()
    }

    func forceLock(reason: AutoLockController.LockReason) {
        guard security.stage == .unlocked else { return }
        if reason == .idle, isSheetWithinGrace {
            return
        }
        if isBusy {
            security.pendingLock = reason
            return
        }
        if MacAlerts.isPresenting {
            NSApp.abortModal()
        }
        var savedTitle: String?
        var discardedEdits = false
        if editor.isDirty {
            if editor.canSave, saveCurrentDraft() {
                savedTitle = editor.draft.title
            } else {
                discardedEdits = true
            }
        }
        performLock()
        lockNotice = Self.lockNotice(reason: reason, savedTitle: savedTitle, discardedEdits: discardedEdits)
    }

    // Recovery-key and reset-password sheets hold off idle lock, but only for twice the timeout.
    private var isSheetWithinGrace: Bool {
        switch security.activeSheet {
        case .recoveryKey, .resetPassword:
            guard let sheetShownAt else { return true }
            let grace = TimeInterval(AutoLockController.timeoutSeconds) * 2
            return Date().timeIntervalSince(sheetShownAt) < grace
        default:
            return false
        }
    }

    private func restoreSheetAfterUnlock() {
        guard let sheet = sheetToRestoreAfterUnlock else { return }
        sheetToRestoreAfterUnlock = nil
        security.activeSheet = sheet
    }

    private static func lockNotice(
        reason: AutoLockController.LockReason,
        savedTitle: String?,
        discardedEdits: Bool
    ) -> String {
        var lines: [String] = []
        switch reason {
        case .idle:
            let idle = Duration.seconds(AutoLockController.timeoutSeconds)
                .formatted(.units(allowed: [.hours, .minutes], width: .wide))
            lines.append(String(localized: "Locked after \(idle) idle"))
        case .screenLock:
            lines.append(String(localized: "Locked when the screen locked"))
        }
        if let savedTitle {
            lines.append(String(localized: "Your edits to “\(savedTitle)” were saved."))
        } else if discardedEdits {
            lines.append(String(localized: "Unsaved edits could not be kept and were discarded."))
        }
        return lines.joined(separator: "\n")
    }

    func handleTermination() {
        clipboard.clearIfOurs()
    }

    var selectedTOTPConfig: TOTPConfig? {
        guard library.selectedId != nil else { return nil }
        return editor.draft.fields.lazy.compactMap { TOTP.config(for: $0) }.first
    }

    /// Clears everything derived from an unlocked vault. Also used when the vault is found locked at startup.
    func resetForLock() {
        security.pendingLock = nil
        manualLockPending = false
        clipboard.clearIfOurs()
        library.secrets = []
        library.archived = []
        library.trashed = []
        library.clearSelection()
        errorMessage = nil
    }

    private func performLock() {
        // An unseen recovery key must come back after unlock; the user has no other copy of it.
        if case .recoveryKey = security.activeSheet {
            sheetToRestoreAfterUnlock = security.activeSheet
        }
        security.needsPasswordReset = false
        security.activeSheet = nil
        security.hasAutoPrompted = true
        library.stashSessionState()
        session.vault?.lock()
        resetForLock()
        security.stage = .locked
        lockNotice = nil
    }

    private func firePendingLock() {
        if manualLockPending {
            manualLockPending = false
            lock()
            return
        }
        guard let reason = security.pendingLock else { return }
        security.pendingLock = nil
        forceLock(reason: reason)
    }
}
