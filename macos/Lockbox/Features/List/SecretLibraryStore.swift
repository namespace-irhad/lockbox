import SwiftUI

enum SidebarFilter: Hashable {
    case all
    case favorites
    case type(SecretType)
    case folder(String)
    case expiring
    case archive
    case trash
}

struct LibrarySnapshot: Sendable {
    let secrets: [SecretSummary]
    let archived: [SecretSummary]
    let trashed: [SecretSummary]

    init(_ vault: Vault) throws {
        secrets = try vault.listSecrets()
        archived = try vault.listArchived()
        trashed = try vault.listTrashed()
    }
}

@MainActor
final class SecretLibraryStore: ObservableObject {
    private static let quickMatchLimit = 8

    @Published private(set) var secrets: [SecretSummary] = []
    @Published private(set) var archived: [SecretSummary] = []
    @Published private(set) var trashed: [SecretSummary] = []
    @Published private(set) var selectedId: String?
    @Published private(set) var selected: Secret?
    @Published private(set) var selectedChangedExternally = false
    @Published var filter: SidebarFilter = .all
    @Published var searchQuery = ""
    @Published private var pendingFolders: [String] = []
    @Published private var favoriteIds: Set<String> {
        didSet { UserDefaults.standard.set(Array(favoriteIds), forKey: PreferenceKey.favoriteSecretIds) }
    }

    private var lastSearch: (query: String, matchIds: Set<String>)?
    private var stashedSelectedId: String?
    private unowned let appState: AppState

    init(appState: AppState) {
        self.appState = appState
        favoriteIds = Set(UserDefaults.standard.stringArray(forKey: PreferenceKey.favoriteSecretIds) ?? [])
    }

    var visibleSecrets: [SecretSummary] {
        matching(searchQuery, in: items(for: filter))
    }

    func quickMatches(_ query: String) -> [SecretSummary] {
        Array(matching(query, in: secrets).prefix(Self.quickMatchLimit))
    }

    func count(for filter: SidebarFilter) -> Int {
        items(for: filter).count
    }

    func clearFilterIfHidden(_ id: String) {
        guard !visibleSecrets.contains(where: { $0.id == id }) else { return }
        filter = .all
        searchQuery = ""
    }

    var folders: [String] {
        Self.sorted(folders: secrets.map(\.folder) + pendingFolders)
    }

    static func sorted(folders: some Sequence<String>) -> [String] {
        Set(folders).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    var currentFolder: String? {
        if case .folder(let folder) = filter {
            return folder
        }
        return nil
    }

    func addFolder(_ name: String) {
        guard let folder = Self.folderName(name), !folders.contains(folder) else { return }
        withAnimation(Motion.snap) {
            pendingFolders.append(folder)
        }
    }

    func removeEmptyFolder(_ name: String) {
        guard count(for: .folder(name)) == 0 else { return }
        withAnimation(Motion.snap) {
            pendingFolders.removeAll { $0 == name }
        }
        if case .folder(name) = filter {
            filter = .all
        }
    }

    func moveToFolder(id: String, folder: String) {
        guard let folder = Self.folderName(folder) else { return }
        if id == selectedId, appState.editor.isDirty {
            appState.editor.draft.folder = folder
            return
        }
        appState.session.perform {
            try save(id: id, inFolder: folder)
            try reload()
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
        guard let new = Self.folderName(new), new != old else { return }
        guard appState.confirmLeaveEditor() else { return }
        let ids = secrets.filter { $0.folder == old }.map(\.id)
        pendingFolders.removeAll { $0 == old }
        if ids.isEmpty {
            addFolder(new)
            followRenamedFolder(old, to: new)
            return
        }
        appState.session.perform {
            for id in ids {
                try save(id: id, inFolder: new)
            }
            followRenamedFolder(old, to: new)
            try reload()
        }
    }

    func isFavorite(_ id: String) -> Bool {
        favoriteIds.contains(id)
    }

    func toggleFavorite(_ id: String) {
        withAnimation(Motion.snap) {
            if !favoriteIds.insert(id).inserted {
                favoriteIds.remove(id)
            }
        }
    }

    func favoriteActionTitle(_ id: String) -> String {
        isFavorite(id) ? String(localized: "Remove from Favorites") : String(localized: "Add to Favorites")
    }

    func secret(id: String) throws -> Secret {
        try appState.session.require().getSecret(id: id)
    }

    func versions(id: String) throws -> [SecretVersion] {
        try appState.session.require().listVersions(id: id)
    }

    func apply(_ snapshot: LibrarySnapshot) {
        let isFirstLoad = secrets.isEmpty && archived.isEmpty && trashed.isEmpty
        withAnimation(isFirstLoad ? nil : Motion.snap) {
            secrets = snapshot.secrets
            archived = snapshot.archived
            trashed = snapshot.trashed
        }
        lastSearch = nil
    }

    func clear() {
        secrets = []
        archived = []
        trashed = []
        filter = .all
        searchQuery = ""
        pendingFolders = []
        lastSearch = nil
        clearSelection()
    }

    func reload() throws {
        let vault = try appState.session.require()
        apply(try LibrarySnapshot(vault))
        pruneFavorites()
        if let selectedId {
            if let summary = (secrets + archived + trashed).first(where: { $0.id == selectedId }) {
                try reloadSelectionIfStale(vault, summary: summary)
            } else {
                clearSelection()
            }
        }
        resetStrandedFilter()
    }

    func stashSessionState() {
        stashedSelectedId = selectedId
        lastSearch = nil
    }

    func restoreSessionState() {
        defer { stashedSelectedId = nil }
        if let id = stashedSelectedId, secrets.contains(where: { $0.id == id }) {
            applySelect(id)
        }
    }

    func applySelect(_ id: String?) {
        guard let id else {
            clearSelection()
            return
        }
        appState.session.perform {
            select(try secret(id: id))
        }
    }

    func select(_ secret: Secret) {
        selectedId = secret.id
        adopt(secret)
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

    func adopt(_ secret: Secret) {
        selected = secret
        selectedChangedExternally = false
        appState.editor.load(from: secret)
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
            return secrets.filter { $0.folder == folder }
        case .expiring:
            return secrets.filter { Expiry.isSoon($0.expiresAt) }
        case .archive:
            return archived
        case .trash:
            return trashed
        }
    }

    private func matching(_ query: String, in items: [SecretSummary]) -> [SecretSummary] {
        guard !query.isEmpty else { return items }
        let matchIds = matchIds(for: query)
        return items.filter { matchIds.contains($0.id) }
    }

    private func matchIds(for query: String) -> Set<String> {
        if let lastSearch, lastSearch.query == query {
            return lastSearch.matchIds
        }
        guard let ids = try? appState.session.require().searchSecrets(query: query) else { return [] }
        let matchIds = Set(ids)
        lastSearch = (query, matchIds)
        return matchIds
    }

    private static func folderName(_ raw: String) -> String? {
        let name = raw.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : name
    }

    private func reloadSelectionIfStale(_ vault: Vault, summary: SecretSummary) throws {
        guard let selected, selected.updatedAt != summary.updatedAt
            || selected.deletedAt != summary.deletedAt
            || selected.archivedAt != summary.archivedAt
        else { return }
        let wasDirty = appState.editor.isDirty
        let fresh = try vault.getSecret(id: summary.id)
        self.selected = fresh
        if wasDirty, appState.editor.isDirty {
            selectedChangedExternally = true
        } else {
            adopt(fresh)
        }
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
        let known = Set((secrets + archived + trashed).map(\.id))
        let pruned = favoriteIds.intersection(known)
        if pruned != favoriteIds {
            favoriteIds = pruned
        }
    }

    private func followRenamedFolder(_ old: String, to new: String) {
        if case .folder(old) = filter {
            filter = .folder(new)
        }
    }

    private func save(id: String, inFolder folder: String) throws {
        let vault = try appState.session.require()
        let source = try vault.getSecret(id: id)
        _ = try vault.saveSecret(draft: source.makeDraft(id: source.id, folder: folder))
    }
}
