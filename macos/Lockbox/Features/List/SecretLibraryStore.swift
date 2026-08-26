import Foundation

enum SidebarFilter: Hashable {
    case all
    case type(SecretType)
    case folder(String)
}

final class SecretLibraryStore: ObservableObject {
    @Published var secrets: [SecretSummary] = []
    @Published var selectedId: String?
    @Published var selected: Secret?
    @Published var filter: SidebarFilter = .all
    @Published var searchQuery = ""
    @Published var pendingFolders: [String] = []

    private unowned let appState: AppState

    init(appState: AppState) {
        self.appState = appState
    }

    var visibleSecrets: [SecretSummary] {
        var items = secrets
        switch filter {
        case .all:
            break
        case .type(let type):
            items = items.filter { $0.secretType == type }
        case .folder(let folder):
            items = items.filter { $0.project == folder }
        }
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !query.isEmpty {
            items = items.filter { secret in
                secret.title.lowercased().contains(query)
                    || secret.project.lowercased().contains(query)
                    || secret.secretType.singular.lowercased().contains(query)
            }
        }
        return items
    }

    var folders: [String] {
        Set(secrets.map(\.project))
            .union(pendingFolders)
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    var currentFolder: String? {
        if case .folder(let folder) = filter {
            return folder
        }
        return nil
    }

    func addFolder(_ name: String) {
        let target = name.trimmingCharacters(in: .whitespaces)
        guard !target.isEmpty, !folders.contains(target) else { return }
        pendingFolders.append(target)
    }

    func removeEmptyFolder(_ name: String) {
        guard count(for: .folder(name)) == 0 else { return }
        pendingFolders.removeAll { $0 == name }
        if case .folder(name) = filter {
            filter = .all
        }
    }

    func count(for filter: SidebarFilter) -> Int {
        switch filter {
        case .all:
            return secrets.count
        case .type(let type):
            return secrets.filter { $0.secretType == type }.count
        case .folder(let folder):
            return secrets.filter { $0.project == folder }.count
        }
    }

    func reload() throws {
        secrets = try appState.session.require().listSecrets()
        if let selectedId, !secrets.contains(where: { $0.id == selectedId }) {
            clearSelection()
        }
    }

    func applySelect(_ id: String?) {
        selectedId = id
        guard let id else {
            selected = nil
            appState.editor.reset()
            return
        }
        appState.session.perform {
            let secret = try self.appState.session.require().getSecret(id: id)
            self.selected = secret
            self.appState.editor.load(from: secret)
        }
    }

    func selectFirstIfNeeded() {
        if selectedId == nil, let first = secrets.first {
            applySelect(first.id)
        }
    }

    func clearSelection() {
        selectedId = nil
        selected = nil
        appState.editor.reset()
    }

    func moveToFolder(id: String, folder: String) {
        let target = folder.trimmingCharacters(in: .whitespaces)
        guard !target.isEmpty else { return }
        if id == selectedId, appState.editor.isDirty {
            appState.editor.draft.project = target
            return
        }
        appState.session.perform {
            try self.saveWithProject(id: id, project: target)
            try self.reload()
            if id == self.selectedId {
                self.applySelect(id)
            }
        }
    }

    func renameFolder(_ old: String, to new: String) {
        let target = new.trimmingCharacters(in: .whitespaces)
        guard !target.isEmpty, target != old else { return }
        guard appState.confirmLeaveEditor() else { return }
        let ids = secrets.filter { $0.project == old }.map(\.id)
        pendingFolders.removeAll { $0 == old }
        if ids.isEmpty {
            addFolder(target)
            if case .folder(old) = filter {
                filter = .folder(target)
            }
            return
        }
        appState.session.perform {
            for id in ids {
                try self.saveWithProject(id: id, project: target)
            }
            try self.reload()
            if case .folder(old) = self.filter {
                self.filter = .folder(target)
            }
            if let selectedId = self.selectedId, ids.contains(selectedId) {
                self.applySelect(selectedId)
            }
        }
    }

    private func saveWithProject(id: String, project: String) throws {
        let source = try appState.session.require().getSecret(id: id)
        let draft = SecretDraft(
            id: source.id,
            title: source.title,
            project: project,
            environment: source.environment,
            secretType: source.secretType,
            fields: source.fields
        )
        _ = try appState.session.require().saveSecret(draft: draft)
    }
}
