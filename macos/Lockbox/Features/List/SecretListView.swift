import SwiftUI

struct SecretListView: View {
    let appState: AppState
    @ObservedObject var library: SecretLibraryStore
    let editor: EditorStore
    let folderTargets: FolderDropTargets

    @State private var collapsedFolders: Set<String> = []
    @State private var newDraftPlacement: Draft.Placement?
    @State private var drag: ReorderDrag<String>?
    @State private var sidebarFolder: String?
    @State private var heights = RowHeights<String>()
    @FocusState private var focused: Bool
    @SwiftUI.Environment(\.controlActiveState) private var controlActiveState

    private var allowsNewFromContextMenu: Bool {
        library.filter != .trash && library.filter != .archive
    }

    private var showsSpaceDots: Bool {
        library.space == nil && library.usesSeveralSpaces
    }

    private var pendingDraft: Draft.Placement? {
        guard let placement = newDraftPlacement, library.searchQuery.isEmpty else { return nil }
        if let space = library.space, !LibraryNames.same(space, placement.space) { return nil }
        switch library.filter {
        case .all: return placement
        case .folder(let folder): return LibraryNames.same(placement.folder, folder) ? placement : nil
        case .type(let type): return placement.secretType == type ? placement : nil
        case .favorites, .expiring, .archive, .trash: return nil
        }
    }

    var body: some View {
        let visible = library.visibleSecrets
        let pending = pendingDraft
        ZStack {
            if visible.isEmpty && pending == nil {
                emptyState
                    .contentShape(Rectangle())
                    .contextMenu { backgroundMenu }
                    .transition(.opacity)
            } else {
                rowsList(rows(visible, pending: pending))
                    .contextMenu { backgroundMenu }
                    .transition(.opacity)
            }
        }
        .animation(Motion.fade, value: visible.isEmpty && pending == nil)
        .onReceive(editor.pendingPlacement) { newDraftPlacement = $0 }
    }

    @ViewBuilder
    private var backgroundMenu: some View {
        if allowsNewFromContextMenu {
            NewSecretMenuItems(appState: appState)
            Button("New Folder…", action: library.promptNewFolder)
        }
        if library.hasManualOrder {
            Divider()
            Button("Sort by Last Edited", action: library.resetOrder)
        }
    }

    private func rows(_ visible: [SecretSummary], pending: Draft.Placement?) -> [ListRow] {
        guard library.groupsByFolder else {
            let pendingRows = pending.map { [ListRow.pending($0.secretType)] } ?? []
            return pendingRows + visible.map { .secret($0, group: "") }
        }
        return folderGroups(of: visible, adding: pending?.folder).flatMap { group in
            let pendingRows = pending.flatMap { LibraryNames.same($0.folder, group.name) ? [ListRow.pending($0.secretType)] : nil }
            let secretRows = collapsedFolders.contains(group.name) ? [] : group.secrets.map { ListRow.secret($0, group: group.name) }
            return [.header(group.name, count: group.secrets.count)] + (pendingRows ?? []) + secretRows
        }
    }

    private func rowsList(_ rows: [ListRow]) -> some View {
        let layout = dragLayout(rows)
        let emphasized = focused && controlActiveState == .key
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        rowView(row, index: index, rows: rows, layout: layout, emphasized: emphasized)
                            .measuringHeight(row.id, into: heights)
                            .offset(y: layout.offset(index))
                            .animation(layout.from == index ? nil : Motion.snap, value: layout.offset(index))
                            .zIndex(layout.from == index ? 1 : 0)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .accessibilityElement(children: .contain)
                .accessibilityLabel(Text("Secrets"))
                .accessibilityIdentifier("secret-list")
                .transaction(value: library.searchQuery) { $0.animation = nil }
                .animation(Motion.snap, value: rows.map(\.id))
            }
            .focusable()
            .focused($focused)
            .focusEffectDisabled()
            .onKeyPress(.upArrow) { selectNeighbour(by: -1, in: rows) }
            .onKeyPress(.downArrow) { selectNeighbour(by: 1, in: rows) }
            .onDeleteCommand(perform: appState.deleteSelected)
            .onChange(of: rows.map(\.id)) { _, ids in
                if let id = drag?.id, !ids.contains(id) {
                    endDrag()
                }
            }
            .onChange(of: library.selectedId) { _, id in
                guard let id else { return }
                scrollToSelection(id, with: proxy)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if library.filter == .trash {
                    emptyTrashBar
                        .transition(.slideUp)
                }
            }
            .animation(Motion.snap, value: library.filter == .trash)
        }
    }

    @ViewBuilder
    private func rowView(_ row: ListRow, index: Int, rows: [ListRow], layout: DragLayout, emphasized: Bool) -> some View {
        switch row {
        case .header(let name, let count):
            folderHeader(name: name, count: count, targeted: layout.target == .into(name))
                .padding(.top, index == 0 ? 2 : 8)
                .padding(.bottom, 3)
        case .pending(let type):
            PendingDraftRow(editor: editor, type: type)
                .padding(.vertical, 5.5)
        case .secret(let secret, _):
            secretRow(secret, index: index, rows: rows, emphasized: emphasized)
        }
    }

    private var emptyTrashBar: some View {
        VStack(spacing: 0) {
            Divider()
            Button("Empty Trash…", role: .destructive, action: appState.emptyTrash)
                .controlSize(.small)
                .padding(8)
        }
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    private func scrollToSelection(_ id: String, with proxy: ScrollViewProxy) {
        guard let folder = library.secrets.first(where: { $0.id == id })?.folder,
              collapsedFolders.contains(folder)
        else {
            proxy.scrollTo(id)
            return
        }
        collapsedFolders.remove(folder)
        DispatchQueue.main.async { proxy.scrollTo(id) }
    }

    private func select(_ id: String) {
        focused = true
        appState.trySelect(id)
    }

    private func selectNeighbour(by step: Int, in rows: [ListRow]) -> KeyPress.Result {
        let ids = rows.compactMap(\.secretId)
        guard !ids.isEmpty else { return .ignored }
        let current = library.selectedId.flatMap { ids.firstIndex(of: $0) }
        let next = current.map { $0 + step } ?? (step > 0 ? 0 : ids.count - 1)
        guard ids.indices.contains(next) else { return .handled }
        select(ids[next])
        return .handled
    }

    private func folderGroups(of secrets: [SecretSummary], adding extra: String?) -> [(name: String, secrets: [SecretSummary])] {
        let grouped = Dictionary(grouping: secrets) { LibraryNames.key($0.folder) }
        return library.ordered(folders: secrets.map(\.folder) + [extra].compactMap { $0 })
            .map { (name: $0, secrets: grouped[LibraryNames.key($0)] ?? []) }
    }

    private func folderHeader(name: String, count: Int, targeted: Bool) -> some View {
        let collapsed = collapsedFolders.contains(name)
        return Button {
            withAnimation(Motion.snap) {
                if collapsed {
                    collapsedFolders.remove(name)
                } else {
                    collapsedFolders.insert(name)
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(collapsed ? 0 : 90))
                    .frame(width: 10)
                Image(systemName: targeted ? "folder.fill" : "folder")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .contentTransition(.symbolEffect(.replace))
                Text(name)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(verbatim: "\(count)")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .padding(.vertical, 2)
            .padding(.horizontal, 4)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(targeted ? Color.accentColor.opacity(0.18) : .clear)
                    .animation(Motion.fade, value: targeted)
            )
            .padding(.horizontal, -4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(collapsed ? Text("Collapsed") : Text("Expanded"))
        .contextMenu { NewSecretMenuItems(appState: appState, folder: name) }
    }

    private func subtitle(_ secret: SecretSummary) -> (text: String, tint: Color?) {
        if let hint = ExpiryHint(expiresAt: secret.expiresAt) {
            return (hint.text, hint.tint)
        }
        return (fieldNamesSummary(secret) ?? DisplayDate.relative(secret.updatedAt), nil)
    }

    private func fieldNamesSummary(_ secret: SecretSummary) -> String? {
        let names = secret.fieldNames
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        switch secret.secretType {
        case .sshKey:
            return nil
        case .envFile:
            return names.count > 1 ? String(localized: "\(names.count) variables") : nil
        default:
            return names.isEmpty ? nil : names.joined(separator: " · ")
        }
    }

    private func secretRow(_ secret: SecretSummary, index: Int, rows: [ListRow], emphasized: Bool) -> some View {
        let reorderable = allowsNewFromContextMenu
        return rowContent(secret)
            .padding(.vertical, 2.5)
            .selectableRow(selected: library.selectedId == secret.id, emphasized: emphasized) {
                select(secret.id)
            }
            .accessibilityActions {
                if reorderable {
                    Button("Move Up") { move(secret.id, from: index, to: index - 1, in: rows) }
                    Button("Move Down") { move(secret.id, from: index, to: index + 1, in: rows) }
                }
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
            .clickOrDrag(
                enabled: reorderable,
                click: { select(secret.id) },
                drag: { dragSecret(secret.id, with: $0) },
                drop: { dropSecret(in: rows) },
                cancel: endDrag
            )
            .liftedRow(drag?.id == secret.id, outset: EdgeInsets(top: 0, leading: 5, bottom: 0, trailing: 5))
            .contextMenu { rowMenu(secret) }
    }

    @ViewBuilder
    private func rowContent(_ secret: SecretSummary) -> some View {
        switch library.filter {
        case .trash:
            let daysLeft = Expiry.daysUntilPurge(deletedAt: secret.deletedAt ?? "")
            SecretRow(secret: secret, subtitle: (String(localized: "\(daysLeft) days left"), nil))
        case .archive:
            SecretRow(secret: secret, subtitle: subtitle(secret))
        default:
            SecretRow(
                secret: secret,
                isFavorite: library.isFavorite(secret.id),
                spaceTint: showsSpaceDots ? library.spaceTint(secret.space) : nil,
                subtitle: subtitle(secret)
            )
        }
    }

    @ViewBuilder
    private func rowMenu(_ secret: SecretSummary) -> some View {
        switch library.filter {
        case .trash:
            Button("Restore") {
                appState.restoreFromTrash(id: secret.id)
            }
            Divider()
            Button("Delete Forever…", role: .destructive) {
                appState.deleteForever(id: secret.id)
            }
        case .archive:
            Button("Unarchive") {
                appState.unarchiveSecret(id: secret.id)
            }
            Divider()
            moveToTrashButton(secret)
        default:
            activeRowMenu(secret)
        }
    }

    @ViewBuilder
    private func activeRowMenu(_ secret: SecretSummary) -> some View {
        Button(library.favoriteActionTitle(secret.id)) {
            library.toggleFavorite(secret.id)
        }
        Divider()
        Button("Copy All") {
            appState.copyAll(id: secret.id)
        }
        Button("Duplicate") {
            appState.duplicate(id: secret.id)
        }
        Menu("Move to Space") {
            ForEach(library.spaces, id: \.self) { space in
                Button {
                    library.moveToSpace(id: secret.id, space: space)
                } label: {
                    Label { Text(space) } icon: { Image(nsImage: library.spaceMenuDot(space)) }
                }
                .disabled(space == secret.space)
            }
        }
        Menu("Move to Folder") {
            ForEach(library.folders, id: \.self) { folder in
                Button(folder) {
                    library.moveToFolder(id: secret.id, folder: folder)
                }
                .disabled(folder == secret.folder)
            }
            Divider()
            Button("New Folder…") {
                let message = String(localized: "Move “\(secret.title)” to:")
                if let name = MacAlerts.promptNewFolder(message: message) {
                    library.moveToFolder(id: secret.id, folder: name)
                }
            }
        }
        Divider()
        Button("Move to Archive") {
            appState.archiveSecret(id: secret.id)
        }
        moveToTrashButton(secret)
    }

    private func moveToTrashButton(_ secret: SecretSummary) -> some View {
        Button("Move to Trash", role: .destructive) {
            if appState.trySelect(secret.id) {
                appState.deleteSelected()
            }
        }
    }

    private func dragLayout(_ rows: [ListRow]) -> DragLayout {
        guard let drag, let from = rows.firstIndex(where: { $0.id == drag.id }) else { return DragLayout() }
        let gap = heights[drag.id] ?? 0
        let target = sidebarFolder == nil
            ? Reorder.target(
                moving: from,
                by: drag.translation,
                in: rows.map(\.reorderRow),
                heights: heights.heights(of: rows.map(\.id), fallback: gap),
                spacing: 0
            )
            : nil
        return DragLayout(from: from, target: target, gap: gap, translation: drag.translation)
    }

    private func dragSecret(_ id: String, with value: DragGesture.Value) {
        let folder = folderTargets.folder(at: value.location)
        folderTargets.highlight(folder)
        sidebarFolder = folder
        drag = ReorderDrag(id: id, translation: value.translation.height)
    }

    private func dropSecret(in rows: [ListRow]) {
        let layout = dragLayout(rows)
        let folder = sidebarFolder
        guard let drag, let from = layout.from else { return endDrag() }
        folderTargets.highlight(nil)
        sidebarFolder = nil
        withAnimation(Motion.snap) {
            if let folder {
                library.moveToFolder(id: drag.id, folder: folder)
            } else if let target = layout.target, let drop = Reorder.drop(moving: from, to: target, in: rows.map(\.reorderRow)) {
                apply(drop, to: drag.id)
            }
            self.drag = nil
        }
    }

    private func endDrag() {
        folderTargets.highlight(nil)
        sidebarFolder = nil
        withAnimation(Motion.snap) { drag = nil }
    }

    private func move(_ id: String, from: Int, to: Int, in rows: [ListRow]) {
        let reorderRows = rows.map(\.reorderRow)
        guard reorderRows.indices.contains(to), let drop = Reorder.drop(moving: from, to: .slot(to), in: reorderRows) else { return }
        withAnimation(Motion.snap) { apply(drop, to: id) }
    }

    private func apply(_ drop: ReorderDrop, to id: String) {
        switch drop {
        case .beside(let anchor, let after):
            library.move(id, beside: anchor, after: after)
        case .into(let folder):
            library.moveToFolder(id: id, folder: folder)
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if !library.searchQuery.isEmpty {
            EmptyStateView(
                systemImage: "magnifyingglass",
                title: "No matches for “\(library.searchQuery)”",
                message: "Try a different search.",
                iconSize: 28
            )
        } else {
            switch library.filter {
            case .archive:
                EmptyStateView(
                    systemImage: "archivebox",
                    title: "Archive is empty",
                    message: "Archived secrets stay out of lists and search."
                )
            case .trash:
                EmptyStateView(
                    systemImage: "trash",
                    title: "Trash is empty",
                    message: "Deleted secrets stay here for \(VaultLimits.trashRetentionDays) days."
                )
            case .folder:
                EmptyStateView(
                    systemImage: "folder",
                    title: "No secrets in this folder",
                    message: "Create one with ⌘N.",
                    buttonTitle: "New Secret",
                    action: { appState.newSecret() }
                )
            case .favorites:
                EmptyStateView(
                    systemImage: "star",
                    title: "No favorites",
                    message: "Click the star on a secret to add it."
                )
            case .expiring:
                EmptyStateView(
                    systemImage: "clock.badge.exclamationmark",
                    title: "Nothing expiring soon",
                    message: "Secrets expiring within \(Expiry.warningDays) days appear here."
                )
            case .type(let type):
                EmptyStateView(
                    systemImage: type.symbol,
                    title: type.emptyListTitle,
                    iconSize: 28,
                    buttonTitle: type.addButtonTitle,
                    action: { appState.newSecret(type: type) }
                )
            case .all:
                EmptyStateView(
                    systemImage: nil,
                    title: "No secrets yet",
                    message: "Create one with ⌘N, or paste a .env file into a new secret.",
                    buttonTitle: "New Secret",
                    action: { appState.newSecret() }
                )
            }
        }
    }
}

private enum ListRow {
    case header(String, count: Int)
    case secret(SecretSummary, group: String)
    case pending(SecretType)

    var id: String {
        switch self {
        case .header(let name, _): "folder:" + name
        case .secret(let secret, _): secret.id
        case .pending: "pending"
        }
    }

    var secretId: String? {
        if case .secret(let secret, _) = self { return secret.id }
        return nil
    }

    var reorderRow: ReorderRow {
        switch self {
        case .header(let name, _): .header(name)
        case .secret(let secret, let group): .item(secret.id, group: group)
        case .pending: .fixed
        }
    }
}

private struct DragLayout {
    var from: Int?
    var target: ReorderTarget?
    var gap: CGFloat = 0
    var translation: CGFloat = 0

    func offset(_ index: Int) -> CGFloat {
        guard let from else { return 0 }
        if index == from { return translation }
        guard case .slot(let to) = target else { return 0 }
        return Reorder.offset(of: index, moving: from, to: to, gap: gap)
    }
}

private struct PendingDraftRow: View {
    @ObservedObject var editor: EditorStore
    let type: SecretType

    var body: some View {
        let title = editor.draft.title
        HStack(spacing: 9) {
            SecretTypeTile(type: type, side: 28)
                .saturation(0)
            VStack(alignment: .leading, spacing: 2) {
                Text(title.isEmpty ? String(localized: "Untitled") : title)
                    .lineLimit(1)
                Text("Not saved")
                    .font(.caption)
                    .italic()
            }
            Spacer(minLength: 4)
        }
        .foregroundStyle(.secondary)
        .opacity(0.7)
        .padding(.vertical, 3)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(0.06))
                .padding(.horizontal, -5)
                .padding(.vertical, -2)
        )
        .transition(.opacity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("\(title), not saved"))
    }
}
