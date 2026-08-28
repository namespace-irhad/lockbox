import Foundation

enum SidebarFilter: Hashable {
    case all
    case favorites
    case type(SecretType)
    case folder(String)
    case expiring
    case archive
    case trash
}

final class SecretLibraryStore: ObservableObject {
    private static let favoritesKey = "favoriteSecretIds"

    @Published var secrets: [SecretSummary] = []
    @Published var archived: [SecretSummary] = []
    @Published var trashed: [SecretSummary] = []
    @Published var selectedId: String?
    @Published var selected: Secret?
    @Published var filter: SidebarFilter = .all
    @Published var searchQuery = ""
    @Published var pendingFolders: [String] = []
    @Published var favoriteIds: Set<String>

    private var stashedSelectedId: String?
    private unowned let appState: AppState

    init(appState: AppState) {
        self.appState = appState
        favoriteIds = Set(UserDefaults.standard.stringArray(forKey: Self.favoritesKey) ?? [])
    }

    var visibleSecrets: [SecretSummary] {
        var items: [SecretSummary]
        switch filter {
        case .all:
            items = secrets
        case .favorites:
            items = secrets.filter { favoriteIds.contains($0.id) }
        case .type(let type):
            items = secrets.filter { $0.secretType == type }
        case .folder(let folder):
            items = secrets.filter { $0.project == folder }
        case .expiring:
            items = secrets.filter(Self.isExpiringSoon)
        case .archive:
            items = archived
        case .trash:
            items = trashed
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
        case .favorites:
            return secrets.filter { favoriteIds.contains($0.id) }.count
        case .type(let type):
            return secrets.filter { $0.secretType == type }.count
        case .folder(let folder):
            return secrets.filter { $0.project == folder }.count
        case .expiring:
            return secrets.filter(Self.isExpiringSoon).count
        case .archive:
            return archived.count
        case .trash:
            return trashed.count
        }
    }

    func quickMatches(_ query: String) -> [SecretSummary] {
        let trimmed = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !trimmed.isEmpty else {
            return Array(secrets.prefix(8))
        }
        return Array(
            secrets
                .filter {
                    $0.title.lowercased().contains(trimmed)
                        || $0.project.lowercased().contains(trimmed)
                }
                .prefix(8)
        )
    }

    static let expiryWarningDays = 14

    static func daysUntilExpiry(_ secret: SecretSummary) -> Int? {
        guard let expires = secret.expiresAt, let date = DisplayDate.parse(expires) else {
            return nil
        }
        return Int((date.timeIntervalSinceNow / 86_400).rounded(.up))
    }

    static func isExpiringSoon(_ secret: SecretSummary) -> Bool {
        guard let days = daysUntilExpiry(secret) else { return false }
        return days <= expiryWarningDays
    }

    func isFavorite(_ id: String) -> Bool {
        favoriteIds.contains(id)
    }

    func toggleFavorite(_ id: String) {
        if !favoriteIds.insert(id).inserted {
            favoriteIds.remove(id)
        }
        UserDefaults.standard.set(Array(favoriteIds), forKey: Self.favoritesKey)
    }

    func stashSessionState() {
        stashedSelectedId = selectedId
    }

    func restoreSessionState() {
        defer { stashedSelectedId = nil }
        if let id = stashedSelectedId, secrets.contains(where: { $0.id == id }) {
            applySelect(id)
        }
    }

    func reload() throws {
        let vault = try appState.session.require()
        secrets = try vault.listSecrets()
        archived = try vault.listArchive()
        trashed = try vault.listTrash()
        pruneFavorites()
        if let selectedId,
           !secrets.contains(where: { $0.id == selectedId }),
           !archived.contains(where: { $0.id == selectedId }),
           !trashed.contains(where: { $0.id == selectedId })
        {
            clearSelection()
        }
        resetStrandedFilter()
    }

    private func resetStrandedFilter() {
        switch filter {
        case .archive where archived.isEmpty:
            filter = .all
        case .expiring where count(for: .expiring) == 0:
            filter = .all
        case .type(let type) where count(for: .type(type)) == 0:
            filter = .all
        default:
            break
        }
    }

    private func pruneFavorites() {
        let known = Set(secrets.map(\.id))
            .union(archived.map(\.id))
            .union(trashed.map(\.id))
        let pruned = favoriteIds.intersection(known)
        if pruned != favoriteIds {
            favoriteIds = pruned
            UserDefaults.standard.set(Array(pruned), forKey: Self.favoritesKey)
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

    func acceptDrop(ids: [String], into folder: String) -> Bool {
        let known = ids.filter { id in
            secrets.contains { $0.id == id }
        }
        guard !known.isEmpty else { return false }
        for id in known {
            moveToFolder(id: id, folder: folder)
        }
        return true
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
        let draft = source.makeDraft(id: source.id, project: project)
        _ = try appState.session.require().saveSecret(draft: draft)
    }
}
