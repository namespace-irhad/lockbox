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
    /// The selected secret changed outside the editor (CLI, menu bar) while the draft had unsaved edits.
    /// Saving now would overwrite that change; cleared when the draft is reloaded.
    @Published private(set) var selectedChangedExternally = false
    @Published var filter: SidebarFilter = .all
    @Published var searchQuery = "" {
        didSet { refreshDeepMatches(for: searchQuery) }
    }
    @Published var pendingFolders: [String] = []
    @Published var favoriteIds: Set<String>
    @Published private var deepMatchIds: Set<String> = []
    @Published private(set) var isDeepSearching = false

    private static let deepSearchDelay = 0.15
    private let deepSearchQueue = DispatchQueue(label: "ba.lockbox.deep-search", qos: .userInitiated)
    private var deepSearchWork: DispatchWorkItem?
    private var deepSearchGeneration = 0
    private var deepSearchQuery = ""
    private var stashedSelectedId: String?
    private unowned let appState: AppState

    init(appState: AppState) {
        self.appState = appState
        favoriteIds = Set(UserDefaults.standard.stringArray(forKey: Self.favoritesKey) ?? [])
    }

    private func items(for filter: SidebarFilter) -> [SecretSummary] {
        switch filter {
        case .all:
            return secrets
        case .favorites:
            return secrets.filter { favoriteIds.contains($0.id) }
        case .type(let type):
            return secrets.filter { $0.secretType == type }
        case .folder(let folder):
            return secrets.filter { $0.project == folder }
        case .expiring:
            return secrets.filter(Self.isExpiringSoon)
        case .archive:
            return archived
        case .trash:
            return trashed
        }
    }

    var visibleSecrets: [SecretSummary] {
        var items = items(for: filter)
        let query = Self.normalize(searchQuery)
        if !query.isEmpty {
            items = items.filter { secret in
                deepMatchIds.contains(secret.id)
                    || secret.title.lowercased().contains(query)
                    || secret.project.lowercased().contains(query)
                    || secret.secretType.singular.lowercased().contains(query)
            }
        }
        return items
    }

    /// Drops the filter and search when `id` is not currently listed.
    func reveal(_ id: String) {
        guard !visibleSecrets.contains(where: { $0.id == id }) else { return }
        filter = .all
        searchQuery = ""
    }

    private static func normalize(_ query: String) -> String {
        query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private func refreshDeepMatches(for query: String) {
        deepSearchWork?.cancel()
        deepSearchGeneration &+= 1
        let normalized = Self.normalize(query)
        if normalized != deepSearchQuery {
            deepSearchQuery = normalized
            deepMatchIds = []
        }
        guard !normalized.isEmpty, let vault = try? appState.session.require() else {
            deepMatchIds = []
            isDeepSearching = false
            return
        }
        isDeepSearching = true
        let generation = deepSearchGeneration
        let work = DispatchWorkItem { [weak self] in
            let ids = try? vault.searchSecretText(query: normalized)
            DispatchQueue.main.async {
                guard let self, self.deepSearchGeneration == generation else { return }
                if let ids {
                    self.deepMatchIds = Set(ids)
                }
                self.isDeepSearching = false
            }
        }
        deepSearchWork = work
        deepSearchQueue.asyncAfter(deadline: .now() + Self.deepSearchDelay, execute: work)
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
        items(for: filter).count
    }

    func quickMatches(_ query: String) -> [SecretSummary] {
        let trimmed = Self.normalize(query)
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

    static func daysUntilExpiry(_ expiresAt: String?) -> Int? {
        guard let expires = expiresAt, let date = DisplayDate.parse(expires) else { return nil }
        return Int((date.timeIntervalSinceNow / .day).rounded(.up))
    }

    static func isExpiringSoon(_ secret: SecretSummary) -> Bool {
        guard let days = daysUntilExpiry(secret.expiresAt) else { return false }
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
        refreshDeepMatches(for: "")
    }

    func restoreSessionState() {
        defer { stashedSelectedId = nil }
        refreshDeepMatches(for: searchQuery)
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
        if let selectedId {
            if let summary = summary(for: selectedId) {
                try refreshSelected(vault, summary: summary)
            } else {
                clearSelection()
            }
        }
        resetStrandedFilter()
        refreshDeepMatches(for: searchQuery)
    }

    private func summary(for id: String) -> SecretSummary? {
        for list in [secrets, archived, trashed] {
            if let match = list.first(where: { $0.id == id }) {
                return match
            }
        }
        return nil
    }

    // Re-fetches the selection when the stored row changed under it. A clean draft follows the
    // vault; a dirty one is kept and flagged so the editor can surface the conflict.
    private func refreshSelected(_ vault: Vault, summary: SecretSummary) throws {
        guard let selected, selected.updatedAt != summary.updatedAt
            || selected.deletedAt != summary.deletedAt
            || selected.archivedAt != summary.archivedAt
        else { return }
        let wasDirty = appState.editor.isDirty
        let fresh = try vault.getSecret(id: summary.id)
        self.selected = fresh
        if !wasDirty || !appState.editor.isDirty {
            appState.editor.load(from: fresh)
            selectedChangedExternally = false
        } else {
            selectedChangedExternally = true
        }
    }

    /// Adopts `secret` as the selection and reloads the draft from it, so `reload()` has nothing to re-fetch.
    func syncEditor(to secret: Secret) {
        selected = secret
        selectedChangedExternally = false
        appState.editor.load(from: secret)
    }

    private func resetStrandedFilter() {
        switch filter {
        case .archive where archived.isEmpty:
            filter = .all
        case .expiring where count(for: .expiring) == 0:
            filter = .all
        case .type(let type) where count(for: .type(type)) == 0:
            filter = .all
        case .folder(let folder) where !folders.contains(folder):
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
        guard let id else {
            clearSelection()
            return
        }
        appState.session.perform {
            let secret = try self.appState.session.require().getSecret(id: id)
            self.selectedId = id
            self.selected = secret
            self.selectedChangedExternally = false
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
        selectedChangedExternally = false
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
            if case .folder(old) = self.filter {
                self.filter = .folder(target)
            }
            try self.reload()
        }
    }

    private func saveWithProject(id: String, project: String) throws {
        let source = try appState.session.require().getSecret(id: id)
        let draft = source.makeDraft(id: source.id, project: project)
        _ = try appState.session.require().saveSecret(draft: draft)
    }
}
