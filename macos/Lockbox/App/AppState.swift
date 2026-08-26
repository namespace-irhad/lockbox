import AppKit
import Foundation
import SwiftUI

final class AppState: ObservableObject {
    static let minimumPasswordLength = 15

    @Published var isBusy = false
    @Published var errorMessage: String?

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
            let support = FileManager.default.urls(
                for: .applicationSupportDirectory,
                in: .userDomainMask
            )[0].appendingPathComponent("Lockbox", isDirectory: true)
            try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
            vaultPath = support.appendingPathComponent("vault.db").path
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

    func newSecret(type: SecretType = .secureItem) {
        guard security.stage == .unlocked else { return }
        guard confirmLeaveEditor() else { return }
        let draft = SecretDraft(
            id: nil,
            title: String(localized: "New \(type.singular.lowercased())"),
            project: library.currentFolder ?? "Personal",
            environment: .development,
            secretType: type,
            fields: type.starterFields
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
            let draft = SecretDraft(
                id: nil,
                title: String(localized: "\(source.title) copy"),
                project: source.project,
                environment: source.environment,
                secretType: source.secretType,
                fields: source.fields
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
        guard MacAlerts.confirmDelete(name: selected.title) else { return }
        let id = selected.id
        session.perform {
            try self.session.require().deleteSecret(id: id)
            self.library.clearSelection()
            try self.library.reload()
        }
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
        if editor.isDirty, library.selectedId != nil,
           !editor.draft.title.trimmingCharacters(in: .whitespaces).isEmpty
        {
            saveCurrentDraft()
        }
        performLock()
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
        clipboard.copy(field.value, mark: .field(field.id))
    }

    func copyPlainText(_ text: String) {
        guard !text.isEmpty else { return }
        clipboard.copy(text, mark: .all)
    }

    func copyTransient(_ text: String) {
        guard !text.isEmpty else { return }
        clipboard.copy(text, mark: .none)
    }

    func copyAll(id: String? = nil) {
        guard let targetId = id ?? library.selectedId else { return }
        if targetId == library.selectedId {
            let text = EditorStore.textForCopy(
                type: editor.draft.secretType,
                fields: editor.draft.fields
            )
            guard !text.isEmpty else { return }
            clipboard.copy(text, mark: .all)
            return
        }
        session.perform {
            let secret = try self.session.require().getSecret(id: targetId)
            let text = EditorStore.textForCopy(
                type: secret.secretType,
                fields: secret.fields.map(EditorField.init)
            )
            guard !text.isEmpty else { return }
            self.clipboard.copy(text, mark: .none)
        }
    }

    private func performLock() {
        security.needsPasswordReset = false
        security.pendingLock = nil
        security.activeSheet = nil
        clipboard.clearIfOurs()
        session.vault?.lock()
        library.secrets = []
        library.clearSelection()
        library.searchQuery = ""
        library.pendingFolders = []
        security.stage = .locked
        errorMessage = nil
    }

    private func firePendingLock() {
        guard let reason = security.pendingLock else { return }
        security.pendingLock = nil
        forceLock(reason: reason)
    }
}
