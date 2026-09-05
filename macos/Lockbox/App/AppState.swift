import AppKit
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

    func requestSelect(_ id: String?) {
        if id == library.selectedId { return }
        guard confirmLeaveEditor() else { return }
        library.applySelect(id)
    }

    func revealAndSelect(_ id: String) {
        if !library.visibleSecrets.contains(where: { $0.id == id }) {
            library.filter = .all
            library.searchQuery = ""
        }
        requestSelect(id)
    }

    func newSecret(type: SecretType = .secureItem, title: String? = nil) {
        guard security.stage == .unlocked else { return }
        guard confirmLeaveEditor() else { return }
        let draft = SecretDraft(
            id: nil,
            title: title ?? type.defaultTitle,
            project: library.currentFolder ?? "Personal",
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
            self.library.applySelect(saved.id)
        }
    }

    @discardableResult
    func saveCurrentDraft() -> Bool {
        guard let id = library.selectedId else { return false }
        guard !editor.draft.title.trimmingCharacters(in: .whitespaces).isEmpty else {
            errorMessage = String(localized: "Give the secret a name before saving.")
            return false
        }
        var saved = false
        session.perform {
            let secret = try self.session.require()
                .saveSecret(draft: self.editor.draft.toSecretDraft(id: id))
            try self.library.reload()
            self.library.applySelect(secret.id)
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
            if targetId == self.library.selectedId {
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
            try self.library.reload()
            self.library.applySelect(secret.id)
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
        editor.load(from: secret)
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

    func lock() {
        guard confirmLeaveEditor() else { return }
        performLock()
    }

    func forceLock(reason: AutoLockController.LockReason) {
        guard security.stage == .unlocked else { return }
        if reason == .idle {
            switch security.activeSheet {
            case .recoveryKey, .resetPassword:
                return
            default:
                break
            }
        }
        if isBusy {
            security.pendingLock = reason
            return
        }
        if MacAlerts.isPresenting {
            NSApp.abortModal()
        }
        var savedTitle: String?
        if editor.isDirty, library.selectedId != nil,
           !editor.draft.title.trimmingCharacters(in: .whitespaces).isEmpty,
           saveCurrentDraft()
        {
            savedTitle = editor.draft.title.trimmingCharacters(in: .whitespaces)
        }
        performLock()
        lockNotice = Self.lockNotice(reason: reason, savedTitle: savedTitle)
    }

    private static func lockNotice(reason: AutoLockController.LockReason, savedTitle: String?) -> String {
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
        }
        return lines.joined(separator: "\n")
    }

    func handleTermination() {
        clipboard.clearIfOurs()
    }

    func exportBackup(to url: URL) {
        session.perform {
            try self.session.require().exportBackup(destination: url.path)
        }
        if let errorMessage {
            MacAlerts.info(
                title: String(localized: "Backup Failed"),
                message: errorMessage
            )
        } else {
            MacAlerts.info(
                title: String(localized: "Backup Saved"),
                message: String(localized: "The encrypted backup unlocks with your current master password or recovery key. Store it on another disk or drive.")
            )
        }
    }

    func restoreBackup(from url: URL) {
        guard security.stage != .unlocked, !isBusy else { return }
        do {
            try validateBackup(at: url)
        } catch {
            errorMessage = String(localized: "That file is not a Lockbox vault backup.")
            return
        }
        guard MacAlerts.confirmRestore() else { return }
        let fm = FileManager.default
        let stamp = Int(Date().timeIntervalSince1970 * 1000)
        var movedSuffixes: [String] = []
        do {
            session.close()
            for suffix in ["", "-wal", "-shm"] {
                let current = vaultPath + suffix
                if fm.fileExists(atPath: current) {
                    try fm.moveItem(
                        atPath: current,
                        toPath: vaultPath + ".pre-restore-\(stamp)" + suffix
                    )
                    movedSuffixes.append(suffix)
                }
            }
            try fm.copyItem(atPath: url.path, toPath: vaultPath)
            try session.open(path: vaultPath)
            try security.refreshStage()
            errorMessage = nil
        } catch {
            errorMessage = VaultSession.message(for: error)
            try? fm.removeItem(atPath: vaultPath)
            for suffix in movedSuffixes {
                try? fm.moveItem(
                    atPath: vaultPath + ".pre-restore-\(stamp)" + suffix,
                    toPath: vaultPath + suffix
                )
            }
            try? session.open(path: vaultPath)
            try? security.refreshStage()
        }
    }

    private func validateBackup(at url: URL) throws {
        defer {
            let base = url.path
            let lockPath = (base as NSString).deletingPathExtension + ".db.lock"
            for artifact in [base + "-wal", base + "-shm", lockPath] {
                try? FileManager.default.removeItem(atPath: artifact)
            }
        }
        let probe = try Vault.open(path: url.path)
        let status = try probe.status()
        guard status.initialized else {
            throw VaultError.NotInitialized
        }
    }

    func copyField(_ field: EditorField) {
        clipboard.copy(field.value, mark: .field(field.id), label: field.displayName)
    }

    func copyPlainText(_ text: String, label: String? = nil) {
        guard !text.isEmpty else { return }
        clipboard.copy(text, mark: .all, label: label)
    }

    func copyTransient(_ text: String, label: String? = nil) {
        guard !text.isEmpty else { return }
        clipboard.copy(text, mark: .none, label: label)
    }

    func copyAll(id: String? = nil) {
        guard let targetId = id ?? library.selectedId else { return }
        let label = String(localized: "All fields")
        if targetId == library.selectedId {
            let text = EditorStore.textForCopy(
                type: editor.draft.secretType,
                fields: editor.draft.fields
            )
            guard !text.isEmpty else { return }
            clipboard.copy(text, mark: .all, label: label)
            return
        }
        session.perform {
            let secret = try self.session.require().getSecret(id: targetId)
            let text = EditorStore.textForCopy(
                type: secret.secretType,
                fields: secret.editorFields
            )
            guard !text.isEmpty else { return }
            self.clipboard.copy(text, mark: .none, label: label)
        }
    }

    var primaryCopyLabel: String? {
        guard security.stage == .unlocked, library.selectedId != nil else { return nil }
        let draft = editor.draft
        if draft.secretType.usesTextEditor {
            return draft.body.isEmpty ? nil : draft.secretType.bodyLabel
        }
        return draft.primaryField?.displayName
    }

    func copyPrimary() {
        guard let label = primaryCopyLabel else { return }
        let draft = editor.draft
        if draft.secretType.usesTextEditor {
            clipboard.copy(draft.body, mark: .none, label: label)
        } else if let field = draft.primaryField {
            copyField(field)
        }
    }

    func copyPrimary(id: String) {
        session.perform {
            let secret = try self.session.require().getSecret(id: id)
            guard let field = secret.primaryField else { return }
            let label = secret.secretType.usesTextEditor
                ? secret.secretType.bodyLabel
                : field.displayName
            self.clipboard.copy(field.value, mark: .none, label: label)
        }
    }

    var selectedTOTPConfig: TOTPConfig? {
        guard library.selectedId != nil else { return nil }
        return editor.draft.fields.lazy.compactMap { TOTP.config(for: $0) }.first
    }

    func copyTOTP() {
        guard let config = selectedTOTPConfig else { return }
        copyTransient(TOTP.code(config), label: String(localized: "One-time code"))
    }

    private func performLock() {
        security.needsPasswordReset = false
        security.pendingLock = nil
        security.activeSheet = nil
        security.hasAutoPrompted = true
        clipboard.clearIfOurs()
        library.stashSessionState()
        session.vault?.lock()
        library.secrets = []
        library.archived = []
        library.trashed = []
        library.clearSelection()
        security.stage = .locked
        errorMessage = nil
        lockNotice = nil
    }

    private func firePendingLock() {
        guard let reason = security.pendingLock else { return }
        security.pendingLock = nil
        forceLock(reason: reason)
    }
}
