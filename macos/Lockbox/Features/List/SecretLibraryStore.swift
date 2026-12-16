import Combine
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

struct LibrarySnapshot: Sendable {
    let secrets: [SecretSummary]
    let archived: [SecretSummary]
    let trashed: [SecretSummary]
    let uiState: String

    init(_ vault: Vault) throws {
        secrets = try vault.listSecrets()
        archived = try vault.listArchived()
        trashed = try vault.listTrashed()
        uiState = (try? vault.uiState()) ?? ""
    }
}

@MainActor
final class SecretLibraryStore: ObservableObject {
    private static let quickMatchLimit = 8
    private static let searchDelay: Duration = .milliseconds(100)
    private static let legacyFolderOrderKey = "folderOrder"

    @Published private(set) var secrets: [SecretSummary] = []
    @Published private(set) var archived: [SecretSummary] = []
    @Published private(set) var trashed: [SecretSummary] = []
    @Published private(set) var selectedId: String? {
        didSet {
            if let selectedId, selectedId != oldValue {
                UserDefaults.standard.set(selectedId, forKey: PreferenceKey.lastSelectedSecretId)
            }
        }
    }
    @Published private(set) var selected: Secret?
    @Published private(set) var selectedChangedExternally = false
    @Published var filter: SidebarFilter = .all
    @Published private(set) var space: String? {
        didSet {
            guard space != oldValue else { return }
            refreshSpaces()
            resetStrandedFilter()
        }
    }
    @Published private(set) var spaces: [String] = []
    @Published private(set) var usesSeveralSpaces = false
    @Published private(set) var searchQuery = ""
    @Published private var searchMatchIds: Set<String> = []
    @Published private var pendingFolders: [String: [String]] = [:]
    @Published private var pendingSpaces: [String] = [] {
        didSet { refreshSpaces() }
    }
    @Published private var favoriteIds: Set<String> {
        didSet { UserDefaults.standard.set(Array(favoriteIds), forKey: PreferenceKey.favoriteSecretIds) }
    }
    @Published private var manualOrder: [String] {
        didSet { UserDefaults.standard.set(manualOrder, forKey: PreferenceKey.secretOrder) }
    }
    @Published private var folderOrders: [String: [String]] = [:]

    private var spaceIndexes: [String: Int] = [:]
    private var pendingSearch: Task<Void, Never>?
    private var stashedSelectedId: String?
    private unowned let appState: AppState

    init(appState: AppState) {
        self.appState = appState
        favoriteIds = Set(UserDefaults.standard.stringArray(forKey: PreferenceKey.favoriteSecretIds) ?? [])
        manualOrder = UserDefaults.standard.stringArray(forKey: PreferenceKey.secretOrder) ?? []
        refreshSpaces()
    }

    var hasManualOrder: Bool {
        !manualOrder.isEmpty
    }

    func move(_ id: String, beside target: String, after: Bool) {
        guard let moved = secrets.first(where: { $0.id == id }),
              let anchor = secrets.first(where: { $0.id == target }),
              let order = LibraryNames.moving(id, beside: target, after: after, in: secrets.map(\.id))
        else { return }
        manualOrder = order
        secrets = ordered(secrets)
        if !LibraryNames.same(moved.folder, anchor.folder) {
            moveToFolder(id: id, folder: anchor.folder)
        }
    }

    func resetOrder() {
        manualOrder = []
        appState.session.perform {
            try reload()
        }
    }

    private func ordered(_ list: [SecretSummary]) -> [SecretSummary] {
        guard !manualOrder.isEmpty else { return list }
        let rank = Dictionary(manualOrder.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        let unranked = list.filter { rank[$0.id] == nil }
        let ranked = list.filter { rank[$0.id] != nil }.sorted { rank[$0.id]! < rank[$1.id]! }
        return unranked + ranked
    }

    var visibleSecrets: [SecretSummary] {
        let items = items(for: filter)
        guard !searchQuery.isEmpty else { return items }
        return items.filter { searchMatchIds.contains($0.id) }
    }

    var groupsByFolder: Bool {
        switch filter {
        case .all, .favorites, .type: return true
        case .folder, .expiring, .archive, .trash: return false
        }
    }

    var firstVisibleSecret: SecretSummary? {
        let visible = visibleSecrets
        guard groupsByFolder, let folder = ordered(folders: visible.map(\.folder)).first else {
            return visible.first
        }
        return visible.first { LibraryNames.same($0.folder, folder) }
    }

    func search(_ query: String) {
        pendingSearch?.cancel()
        guard !query.isEmpty else {
            searchNow(query)
            return
        }
        pendingSearch = Task { [weak self] in
            try? await Task.sleep(for: Self.searchDelay)
            guard !Task.isCancelled else { return }
            self?.searchNow(query)
        }
    }

    func searchNow(_ query: String) {
        pendingSearch?.cancel()
        pendingSearch = nil
        searchMatchIds = searchIds(query) ?? []
        searchQuery = query
    }

    func searchIds(_ query: String) -> Set<String>? {
        guard !query.isEmpty else { return nil }
        guard let ids = try? appState.session.require().searchSecrets(query: query) else { return [] }
        return Set(ids)
    }

    func quickMatches(_ matchIds: Set<String>?) -> [SecretSummary] {
        let matches = matchIds.map { ids in secrets.filter { ids.contains($0.id) } } ?? secrets
        return Array(matches.prefix(Self.quickMatchLimit))
    }

    func count(for filter: SidebarFilter) -> Int {
        items(for: filter).count
    }

    func clearFilterIfHidden(_ id: String) {
        guard !visibleSecrets.contains(where: { $0.id == id }) else { return }
        space = nil
        filter = .all
        searchNow("")
    }

    func selectSpace(_ new: String?) {
        guard new != space else { return }
        if let selected, let new, !LibraryNames.same(selected.space, new) {
            guard appState.trySelect(nil) else { return }
        }
        space = new
    }

    func spaceIndex(_ space: String) -> Int {
        spaceIndexes[LibraryNames.key(space)] ?? 0
    }

    private func refreshSpaces() {
        let used = (secrets + archived).map(\.space) + pendingSpaces + [space].compactMap { $0 }
        let list = LibraryNames.unique(VaultLimits.defaultSpaces + LibraryNames.sorted(used))
        if list != spaces {
            spaces = list
            spaceIndexes = Dictionary(
                list.enumerated().map { (LibraryNames.key($1), $0) },
                uniquingKeysWith: { first, _ in first }
            )
        }
        if let space, let spelled = list.first(where: { LibraryNames.same($0, space) }), spelled != space {
            self.space = spelled
        }
        let several = LibraryNames.unique(secrets.map(\.space)).count > 1
        if several != usesSeveralSpaces {
            usesSeveralSpaces = several
        }
    }

    func spaceForNewSecret(inFolder folder: String?) -> String {
        if let space {
            return space
        }
        guard let folder else { return VaultLimits.defaultSpace }
        let spacesInFolder = LibraryNames.unique(
            secrets.filter { LibraryNames.same($0.folder, folder) }.map(\.space)
        )
        if spacesInFolder.count == 1, let only = spacesInFolder.first {
            return only
        }
        return VaultLimits.defaultSpace
    }

    func promptNewSpace() {
        let name = MacAlerts.promptText(
            title: String(localized: "New Space"),
            message: String(localized: "Spaces keep things like work and personal apart.")
        )
        guard let name = name.flatMap(Self.folderName) else { return }
        guard let existing = spaces.first(where: { LibraryNames.same($0, name) }) else {
            pendingSpaces.append(name)
            selectSpace(name)
            return
        }
        selectSpace(existing)
    }

    func canRemoveSpace(_ name: String) -> Bool {
        !VaultLimits.defaultSpaces.contains { LibraryNames.same($0, name) }
            && !(secrets + archived).contains { LibraryNames.same($0.space, name) }
    }

    func removeSpace(_ name: String) {
        guard canRemoveSpace(name) else { return }
        pendingSpaces.removeAll { LibraryNames.same($0, name) }
        if let space, LibraryNames.same(space, name) {
            self.space = nil
        }
    }

    func renameSpace(_ old: String) {
        let name = MacAlerts.promptText(
            title: String(localized: "Rename “\(old)”"),
            message: String(localized: "Secrets in this space will move to the new name."),
            initial: old
        )
        guard let new = name.flatMap(Self.folderName), new != old else { return }
        guard appState.confirmLeaveEditor() else { return }
        appState.session.perform {
            try appState.session.require().renameSpace(old: old, new: new)
            let isNewSpace = !spaces.contains { LibraryNames.same($0, new) && !LibraryNames.same($0, old) }
            pendingSpaces.removeAll { LibraryNames.same($0, old) }
            if isNewSpace {
                pendingSpaces.append(new)
            }
            followRenamedSpace(old, to: new)
            if let space, LibraryNames.same(space, old) {
                self.space = new
            }
            try reload()
        }
    }

    private func followRenamedSpace(_ old: String, to new: String) {
        let (oldKey, newKey) = (LibraryNames.key(old), LibraryNames.key(new))
        guard oldKey != newKey else { return }
        if let folders = pendingFolders.removeValue(forKey: oldKey) {
            pendingFolders[newKey, default: []] += folders
        }
        guard let moved = folderOrders[oldKey] else { return }
        var orders = folderOrders
        orders[oldKey] = nil
        orders[newKey] = LibraryNames.unique((orders[newKey] ?? []) + moved)
        setFolderOrders(orders)
    }

    var visibleTrashIds: [String] {
        inSpace(trashed).map(\.id)
    }

    var recentSecrets: [SecretSummary] {
        secrets.sorted { $0.updatedAt > $1.updatedAt }
    }

    func folders(inSpace space: String) -> [String] {
        let used = secrets.filter { LibraryNames.same($0.space, space) }.map(\.folder)
        return LibraryNames.sorted(used + (pendingFolders[LibraryNames.key(space)] ?? []))
    }

    private func inSpace(_ list: [SecretSummary]) -> [SecretSummary] {
        guard let space else { return list }
        return list.filter { LibraryNames.same($0.space, space) }
    }

    var folders: [String] {
        let pending = space.map { pendingFolders[LibraryNames.key($0)] ?? [] } ?? pendingFolders.values.flatMap { $0 }
        return ordered(folders: inSpace(secrets).map(\.folder) + pending)
    }

    func ordered(folders: some Sequence<String>) -> [String] {
        LibraryNames.ordered(folders, by: folderOrders[folderOrderSpace] ?? [])
    }

    var hasManualFolderOrder: Bool {
        folderOrders[folderOrderSpace] != nil
    }

    func moveFolder(_ name: String, beside target: String, after: Bool) {
        guard let order = LibraryNames.moving(name, beside: target, after: after, in: folders) else { return }
        var orders = folderOrders
        orders[folderOrderSpace] = order
        setFolderOrders(orders)
    }

    func resetFolderOrder() {
        var orders = folderOrders
        orders[folderOrderSpace] = nil
        setFolderOrders(orders)
    }

    private var folderOrderSpace: String {
        space.map(LibraryNames.key) ?? ""
    }

    private func setFolderOrders(_ orders: [String: [String]]) {
        guard orders != folderOrders else { return }
        folderOrders = orders
        do {
            try appState.session.require().setUiState(state: LibraryUIState(folderOrders: orders).json)
        } catch {
            appState.errorMessage = VaultSession.message(for: error)
        }
    }

    private func adoptUIState(_ stored: String) {
        folderOrders = LibraryUIState(json: stored).folderOrders
        let defaults = UserDefaults.standard
        guard let legacy = defaults.object(forKey: Self.legacyFolderOrderKey) else { return }
        if stored.isEmpty, let orders = legacy as? [String: [String]] {
            let migrated = Dictionary(
                orders.map { (LibraryNames.key($0.key), LibraryNames.unique($0.value)) },
                uniquingKeysWith: { first, _ in first }
            )
            guard (try? appState.session.require().setUiState(state: LibraryUIState(folderOrders: migrated).json)) != nil
            else { return }
            folderOrders = migrated
        }
        defaults.removeObject(forKey: Self.legacyFolderOrderKey)
    }

    var currentFolder: String? {
        if case .folder(let folder) = filter {
            return folder
        }
        return nil
    }

    @discardableResult
    func addFolder(_ name: String, inSpace target: String? = nil) -> String? {
        let target = target ?? space ?? VaultLimits.defaultSpace
        guard let folder = Self.folderName(name) else { return nil }
        if let existing = folders(inSpace: target).first(where: { LibraryNames.same($0, folder) }) {
            return existing
        }
        pendingFolders[LibraryNames.key(target), default: []].append(folder)
        return folder
    }

    func promptNewFolder() {
        guard let name = MacAlerts.promptNewFolder(), let folder = addFolder(name) else { return }
        filter = .folder(folder)
    }

    func removeEmptyFolder(_ name: String) {
        guard count(for: .folder(name)) == 0 else { return }
        forgetPendingFolder(name, inSpace: space)
        if case .folder(name) = filter {
            filter = .all
        }
    }

    private func forgetPendingFolder(_ name: String, inSpace scope: String?) {
        for key in pendingFolders.keys where scope.map({ key == LibraryNames.key($0) }) ?? true {
            pendingFolders[key]?.removeAll { LibraryNames.same($0, name) }
        }
    }

    func moveToFolder(id: String, folder: String) {
        guard let folder = Self.folderName(folder) else { return }
        relocate(id: id, folder: folder)
    }

    func moveToSpace(id: String, space: String) {
        relocate(id: id, space: space)
    }

    private func relocate(id: String, space: String? = nil, folder: String? = nil) {
        if id == selectedId, appState.editor.isDirty {
            if let space {
                appState.editor.draft.space = space
            }
            if let folder {
                appState.editor.draft.folder = folder
            }
            return
        }
        appState.session.perform {
            try appState.session.require().moveSecrets(ids: [id], space: space, folder: folder)
            try reload()
        }
    }

    func isSecret(_ id: String) -> Bool {
        secrets.contains { $0.id == id }
    }

    func renameFolder(_ old: String, to new: String) {
        guard let new = Self.folderName(new), new != old else { return }
        let scope = space
        guard appState.confirmLeaveEditor() else { return }
        let inScope = secrets.filter { summary in scope.map { LibraryNames.same(summary.space, $0) } ?? true }
        let ids = inScope.filter { LibraryNames.same($0.folder, old) }.map(\.id)
        if ids.isEmpty {
            forgetPendingFolder(old, inSpace: scope)
            addFolder(new, inSpace: scope)
            followRenamedFolder(old, to: new, inSpace: scope)
            return
        }
        appState.session.perform {
            try appState.session.require().renameFolder(space: scope, old: old, new: new)
            forgetPendingFolder(old, inSpace: scope)
            followRenamedFolder(old, to: new, inSpace: scope)
            try reload()
        }
    }

    func isFavorite(_ id: String) -> Bool {
        favoriteIds.contains(id)
    }

    func toggleFavorite(_ id: String) {
        if !favoriteIds.insert(id).inserted {
            favoriteIds.remove(id)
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
        secrets = ordered(snapshot.secrets)
        archived = snapshot.archived
        trashed = snapshot.trashed
        adoptUIState(snapshot.uiState)
        refreshSpaces()
        if !searchQuery.isEmpty {
            searchMatchIds = searchIds(searchQuery) ?? []
        }
    }

    func clear() {
        secrets = []
        archived = []
        trashed = []
        filter = .all
        space = nil
        searchNow("")
        pendingFolders = [:]
        pendingSpaces = []
        folderOrders = [:]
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
        followSelectionToItsSpace()
        resetStrandedFilter()
    }

    private func followSelectionToItsSpace() {
        guard let selected, let space, !LibraryNames.same(selected.space, space), !appState.editor.isDirty
        else { return }
        self.space = selected.space
    }

    func stashSessionState() {
        stashedSelectedId = selectedId
    }

    func restoreSessionState() {
        defer { stashedSelectedId = nil }
        let id = stashedSelectedId ?? UserDefaults.standard.string(forKey: PreferenceKey.lastSelectedSecretId)
        if let id, secrets.contains(where: { $0.id == id }) {
            clearFilterIfHidden(id)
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
        let secrets = inSpace(secrets)
        switch filter {
        case .all:
            return secrets
        case .favorites:
            return secrets.filter { favoriteIds.contains($0.id) }
        case .type(let type):
            return secrets.filter { $0.secretType == type }
        case .folder(let folder):
            return secrets.filter { LibraryNames.same($0.folder, folder) }
        case .expiring:
            return secrets.filter { Expiry.isSoon($0.expiresAt) }
        case .archive:
            return inSpace(archived)
        case .trash:
            return inSpace(trashed)
        }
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
        let contentChanged = selected.makeDraft(id: selected.id) != fresh.makeDraft(id: fresh.id)
        self.selected = fresh
        if wasDirty, appState.editor.isDirty {
            selectedChangedExternally = selectedChangedExternally || contentChanged
        } else {
            adopt(fresh)
        }
    }

    private func resetStrandedFilter() {
        switch filter {
        case .archive where count(for: .archive) == 0:
            filter = .all
        case .expiring where count(for: .expiring) == 0:
            filter = .all
        case .type(let type) where count(for: .type(type)) == 0:
            filter = .all
        case .folder(let folder):
            let spelled = folders.first { LibraryNames.same($0, folder) }
            if spelled != folder {
                filter = spelled.map { .folder($0) } ?? .all
            }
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
        let prunedOrder = manualOrder.filter(known.contains)
        if prunedOrder != manualOrder {
            manualOrder = prunedOrder
        }
    }

    private func followRenamedFolder(_ old: String, to new: String, inSpace scope: String?) {
        var orders = folderOrders
        for key in orders.keys where scope.map({ key == LibraryNames.key($0) }) ?? true {
            orders[key] = LibraryNames.renaming(old, to: new, in: orders[key] ?? [])
        }
        setFolderOrders(orders)
        if case .folder(let current) = filter, LibraryNames.same(current, old) {
            filter = .folder(new)
        }
    }
}
