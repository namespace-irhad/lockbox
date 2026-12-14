import SwiftUI

struct SecretListView: View {
    let appState: AppState
    @ObservedObject var library: SecretLibraryStore

    @State private var collapsedFolders: Set<String> = []
    @State private var dropTargetFolder: String?

    private var selection: Binding<String?> {
        Binding(
            get: { library.selectedId },
            set: { id in
                guard let id else { return }
                if !appState.trySelect(id) {
                    restoreListHighlight()
                }
            }
        )
    }

    private var groupsByFolder: Bool {
        switch library.filter {
        case .all, .favorites, .type: return true
        case .folder, .expiring, .archive, .trash: return false
        }
    }

    private var allowsNewFromContextMenu: Bool {
        library.filter != .trash && library.filter != .archive
    }

    var body: some View {
        let visible = library.visibleSecrets
        ZStack {
            if visible.isEmpty {
                emptyState
                    .contentShape(Rectangle())
                    .contextMenu { NewSecretMenuItems(appState: appState) }
                    .transition(.opacity)
            } else {
                rowsList(visible)
                    .contextMenu {
                        if allowsNewFromContextMenu {
                            NewSecretMenuItems(appState: appState)
                        }
                    }
                    .transition(.opacity)
            }
        }
        .animation(Motion.fade, value: visible.isEmpty)
    }

    private func rowsList(_ visible: [SecretSummary]) -> some View {
        ScrollViewReader { proxy in
            List(selection: selection) {
                if groupsByFolder {
                    ForEach(Array(folderGroups(of: visible).enumerated()), id: \.element.name) { index, group in
                        folderHeader(name: group.name, count: group.secrets.count)
                            .padding(.top, index == 0 ? 0 : 2)
                        if !collapsedFolders.contains(group.name) {
                            ForEach(group.secrets, id: \.id, content: row)
                        }
                    }
                } else {
                    ForEach(visible, id: \.id, content: row)
                }
            }
            .listStyle(.inset)
            .animation(Motion.snap, value: visible.map(\.id))
            .onDeleteCommand {
                appState.deleteSelected()
            }
            .onChange(of: library.selectedId) { _, id in
                guard let id else { return }
                proxy.scrollTo(id)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if library.filter == .trash {
                    emptyTrashBar
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(Motion.snap, value: library.filter == .trash)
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

    private func restoreListHighlight() {
        DispatchQueue.main.async { library.objectWillChange.send() }
    }

    private func folderGroups(of secrets: [SecretSummary]) -> [(name: String, secrets: [SecretSummary])] {
        let grouped = Dictionary(grouping: secrets, by: \.folder)
        return SecretLibraryStore.sorted(folders: grouped.keys)
            .map { (name: $0, secrets: grouped[$0] ?? []) }
    }

    private func folderHeader(name: String, count: Int) -> some View {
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
                Image(systemName: "folder.fill")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.tertiary)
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
                    .fill(dropTargetFolder == name ? Color.accentColor.opacity(0.18) : .clear)
                    .animation(Motion.fade, value: dropTargetFolder == name)
            )
            .padding(.horizontal, -4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(collapsed ? Text("Collapsed") : Text("Expanded"))
        .listRowSeparator(.hidden)
        .selectionDisabled()
        .folderDropTarget(name, library: library, highlighted: $dropTargetFolder)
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

    @ViewBuilder
    private func row(_ secret: SecretSummary) -> some View {
        switch library.filter {
        case .trash: trashRow(secret)
        case .archive: archiveRow(secret)
        default: activeRow(secret)
        }
    }

    private func activeRow(_ secret: SecretSummary) -> some View {
        SecretRow(
            secret: secret,
            isFavorite: library.isFavorite(secret.id),
            subtitle: subtitle(secret)
        )
            .draggable(secret.id)
            .secretListRow(id: secret.id, selected: library.selectedId == secret.id)
            .contextMenu {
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
    }

    private func moveToTrashButton(_ secret: SecretSummary) -> some View {
        Button("Move to Trash", role: .destructive) {
            if appState.trySelect(secret.id) {
                appState.deleteSelected()
            }
        }
    }

    private func trashRow(_ secret: SecretSummary) -> some View {
        let daysLeft = Expiry.daysUntilPurge(deletedAt: secret.deletedAt ?? "")
        return SecretRow(secret: secret, subtitle: (String(localized: "\(daysLeft) days left"), nil))
            .secretListRow(id: secret.id, selected: library.selectedId == secret.id)
            .contextMenu {
                Button("Restore") {
                    appState.restoreFromTrash(id: secret.id)
                }
                Divider()
                Button("Delete Forever…", role: .destructive) {
                    appState.deleteForever(id: secret.id)
                }
            }
    }

    private func archiveRow(_ secret: SecretSummary) -> some View {
        SecretRow(secret: secret, subtitle: subtitle(secret))
            .secretListRow(id: secret.id, selected: library.selectedId == secret.id)
            .contextMenu {
                Button("Unarchive") {
                    appState.unarchiveSecret(id: secret.id)
                }
                Divider()
                moveToTrashButton(secret)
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

private extension View {
    func secretListRow(id: String, selected: Bool) -> some View {
        rowHover(selected: selected).tag(id).id(id).listRowSeparator(.hidden)
    }
}
