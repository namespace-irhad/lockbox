import AppKit
import Foundation
import SwiftUI

final class AppState: ObservableObject {
    static let minimumPasswordLength = 15

    @Published var isBusy = false
    @Published var errorMessage: String?

    let clipboard = ClipboardService()
    let session = VaultSession()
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
            try session.open(path: support.appendingPathComponent("vault.db").path)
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
