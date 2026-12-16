import SwiftUI

extension AppState {
    var isEditing: Bool {
        library.selectedId != nil || editor.isNew
    }

    @discardableResult
    func trySelect(_ id: String?) -> Bool {
        if id == library.selectedId { return true }
        guard confirmLeaveEditor() else { return false }
        library.applySelect(id)
        return library.selectedId == id
    }

    func revealAndSelect(_ id: String) {
        library.clearFilterIfHidden(id)
        trySelect(id)
    }

    func newSecret(type: SecretType = .secureItem, title: String? = nil, folder: String? = nil) {
        guard security.showsLibrary else { return }
        let space = library.spaceForNewSecret(inFolder: folder ?? library.currentFolder)
        let folder = folder ?? library.currentFolder ?? VaultLimits.defaultFolder
        let shownSpace = library.space
        guard confirmLeaveEditor() else { return }
        library.clearSelection()
        if shownSpace != nil {
            library.selectSpace(shownSpace)
        }
        editor.beginNew(.new(type: type, title: title, space: space, folder: folder))
    }

    func duplicate(id: String? = nil) {
        guard let targetId = id ?? library.selectedId else { return }
        guard confirmLeaveEditor() else { return }
        session.perform {
            let source = try session.require().getSecret(id: targetId)
            try saveAndSelect(source.makeDraft(id: nil, title: String(localized: "\(source.title) copy")))
        }
    }

    @discardableResult
    func saveCurrentDraft() -> Bool {
        guard isEditing else { return false }
        let title = editor.draft.title.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else {
            errorMessage = String(localized: "Give the secret a name before saving.")
            return false
        }
        guard editor.canSave else { return false }
        editor.draft.title = title
        return session.perform {
            let draft = editor.draft.toSecretDraft(id: library.selectedId)
            try saveAndSelect(draft)
        }
    }

    func deleteSelected() {
        guard library.selected != nil, confirmLeaveEditor(), let selected = library.selected else { return }
        if selected.isTrashed {
            deleteForever(id: selected.id)
            return
        }
        session.perform {
            try session.require().trashSecret(id: selected.id)
            library.clearSelection()
            try library.reload()
        }
    }

    func deleteForever(id: String) {
        guard let summary = library.trashed.first(where: { $0.id == id }) else { return }
        guard MacAlerts.confirmDeleteForever(name: summary.title) else { return }
        session.perform {
            try session.require().purgeSecret(id: id)
            if id == library.selectedId {
                library.clearSelection()
            }
            try library.reload()
        }
    }

    func archiveSecret(id: String? = nil) {
        guard confirmLeaveEditor() else { return }
        changeSecret(id) { vault, targetId in
            try vault.archiveSecret(id: targetId)
        }
    }

    func unarchiveSecret(id: String? = nil) {
        guard confirmLeaveEditor() else { return }
        changeSecret(id) { vault, targetId in
            try vault.unarchiveSecret(id: targetId)
        }
    }

    func restoreFromTrash(id: String? = nil) {
        changeSecret(id) { vault, targetId in
            try vault.restoreSecret(id: targetId)
        }
    }

    func restoreVersion(_ version: UInt32) {
        guard let id = library.selectedId else { return }
        guard confirmLeaveEditor() else { return }
        editor.showingHistory = false
        session.perform {
            let secret = try session.require().restoreVersion(id: id, version: version)
            library.adopt(secret)
            try library.reload()
        }
    }

    func emptyTrash() {
        let ids = library.visibleTrashIds
        guard !ids.isEmpty, MacAlerts.confirmEmptyTrash(count: ids.count) else { return }
        session.perform {
            try session.require().purgeTrashed(ids: ids)
            if let selectedId = library.selectedId, ids.contains(selectedId) {
                library.clearSelection()
            }
            try library.reload()
        }
    }

    func confirmDiscardChanges() {
        guard !editor.isDirty || MacAlerts.confirmDiscard(name: editor.draft.title) else { return }
        discardChanges()
    }

    func discardChanges() {
        if let secret = library.selected {
            library.adopt(secret)
        } else {
            library.clearSelection()
        }
    }

    func confirmLeaveEditor() -> Bool {
        guard editor.isDirty else { return true }
        switch MacAlerts.unsaved(name: editor.draft.title) {
        case .save:
            return saveCurrentDraft()
        case .discard:
            discardChanges()
            return true
        case .cancel:
            return false
        }
    }

    private func saveAndSelect(_ draft: SecretDraft) throws {
        let saved = try save(draft)
        withTransaction(\.disablesAnimations, editor.isNew) {
            library.select(saved)
        }
        try library.reload()
        if draft.id == nil {
            library.clearFilterIfHidden(saved.id)
        }
    }

    private func save(_ draft: SecretDraft) throws -> Secret {
        let vault = try session.require()
        guard draft.id != nil, let lastSeen = library.selected?.updatedAt else {
            return try vault.saveSecret(draft: draft)
        }
        do {
            return try vault.saveSecretIfUnchanged(draft: draft, expectedUpdatedAt: lastSeen)
        } catch VaultError.Conflict {
            try library.reload()
            throw VaultError.Conflict
        }
    }

    private func changeSecret(_ id: String?, _ change: (Vault, String) throws -> Void) {
        guard let targetId = id ?? library.selectedId else { return }
        session.perform {
            try change(session.require(), targetId)
            try library.reload()
        }
    }
}
