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
                if !appState.requestSelect(id) {
                    // The table already moved its highlight; push it back to the real selection.
                    DispatchQueue.main.async { library.objectWillChange.send() }
                }
            }
        )
    }

    private var groups: [(name: String, secrets: [SecretSummary])] {
        let grouped = Dictionary(grouping: library.visibleSecrets, by: \.project)
        return grouped.keys
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
            .map { (name: $0, secrets: grouped[$0] ?? []) }
    }

    private var allowsNewFromContextMenu: Bool {
        library.filter != .trash && library.filter != .archive
    }

    var body: some View {
        Group {
            if library.visibleSecrets.isEmpty {
                emptyState
                    .contentShape(Rectangle())
                    .contextMenu { NewSecretMenuItems(appState: appState) }
            } else {
                rowsList
                    .contextMenu {
                        if allowsNewFromContextMenu {
                            NewSecretMenuItems(appState: appState)
                        }
                    }
            }
        }
    }

    @ViewBuilder
    private var rowsList: some View {
        List(selection: selection) {
            switch library.filter {
            case .trash:
                ForEach(library.visibleSecrets, id: \.id) { secret in
                    trashRow(secret)
                }
            case .archive:
                ForEach(library.visibleSecrets, id: \.id) { secret in
                    archiveRow(secret)
                }
            case .folder, .expiring:
                ForEach(library.visibleSecrets, id: \.id) { secret in
                    row(secret)
                }
            default:
                ForEach(Array(groups.enumerated()), id: \.element.name) { index, group in
                    folderHeader(name: group.name, count: group.secrets.count)
                        .padding(.top, index == 0 ? 0 : 2)
                    if !collapsedFolders.contains(group.name) {
                        ForEach(group.secrets, id: \.id) { secret in
                            row(secret)
                        }
                    }
                }
            }
        }
        .listStyle(.inset)
        .onDeleteCommand {
            appState.deleteSelected()
        }
    }

    private func folderHeader(name: String, count: Int) -> some View {
        Button {
            withAnimation(.snappy) {
                if collapsedFolders.contains(name) {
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
                    .rotationEffect(.degrees(collapsedFolders.contains(name) ? 0 : 90))
                    .frame(width: 10)
                Image(systemName: "folder.fill")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.tertiary)
                Text(name)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(count)")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .padding(.vertical, 2)
            .padding(.horizontal, 4)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(dropTargetFolder == name ? Color.accentColor.opacity(0.18) : .clear)
            )
            .padding(.horizontal, -4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowSeparator(.hidden)
        .selectionDisabled()
        .folderDropTarget(name, library: library, highlighted: $dropTargetFolder)
    }

    private func subtitle(_ secret: SecretSummary) -> (text: String, tint: Color?) {
        if let hint = ExpiryHint(expiresAt: secret.expiresAt) {
            return (hint.text, hint.tint)
        }
        return (detail(secret) ?? DisplayDate.relative(secret.updatedAt), nil)
    }

    /// Describes what's inside using field names only; values never reach the list.
    private func detail(_ secret: SecretSummary) -> String? {
        let names = secret.fieldNames
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        switch secret.secretType {
        case .sshKey:
            return nil
        case .envFile:
            // A single field holds raw pasted text, so there's nothing to count.
            return names.count > 1 ? String(localized: "\(names.count) variables") : nil
        default:
            return names.isEmpty ? nil : names.joined(separator: " · ")
        }
    }

    private func row(_ secret: SecretSummary) -> some View {
        SecretRow(
            secret: secret,
            isFavorite: library.isFavorite(secret.id),
            subtitle: subtitle(secret)
        )
            .draggable(secret.id)
            .tag(secret.id)
            .listRowSeparator(.hidden)
            .contextMenu {
                Button(
                    library.isFavorite(secret.id)
                        ? String(localized: "Remove from Favorites")
                        : String(localized: "Add to Favorites")
                ) {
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
                        .disabled(folder == secret.project)
                    }
                    Divider()
                    Button("New Folder…") {
                        if let name = MacAlerts.promptText(
                            title: String(localized: "New Folder"),
                            message: String(localized: "Move “\(secret.title)” to:"),
                            initial: ""
                        ) {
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
            appState.requestSelect(secret.id)
            if library.selectedId == secret.id {
                appState.deleteSelected()
            }
        }
    }

    private func trashRow(_ secret: SecretSummary) -> some View {
        SecretRow(
            secret: secret,
            subtitle: (
                text: String(
                    localized: "\(DisplayDate.daysUntilPurge(deletedAt: secret.deletedAt ?? "")) days left"
                ),
                tint: nil
            )
        )
        .tag(secret.id)
        .listRowSeparator(.hidden)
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
            .tag(secret.id)
            .listRowSeparator(.hidden)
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
        if library.isDeepSearching {
            EmptyStateView(
                systemImage: "magnifyingglass",
                title: "Searching…"
            )
        } else if !library.searchQuery.isEmpty {
            EmptyStateView(
                systemImage: "magnifyingglass",
                title: "No matches for “\(library.searchQuery)”",
                message: "Try a different search."
            )
        } else {
            switch library.filter {
            case .archive:
                EmptyStateView(
                    systemImage: "archivebox",
                    title: "Archive is empty",
                    message: "Archived secrets stay out of lists and search.",
                    iconSize: 24
                )
            case .trash:
                EmptyStateView(
                    systemImage: "trash",
                    title: "Trash is empty",
                    message: "Deleted secrets stay here for \(VaultLimits.trashRetentionDays) days.",
                    iconSize: 24
                )
            case .folder:
                EmptyStateView(
                    systemImage: "folder",
                    title: "No secrets in this folder",
                    message: "Create one with ⌘N.",
                    iconSize: 24,
                    buttonTitle: "New Secret",
                    action: { appState.newSecret() }
                )
            case .favorites:
                EmptyStateView(
                    systemImage: "star",
                    title: "No favorites",
                    message: "Right-click a secret to add it.",
                    iconSize: 24
                )
            case .expiring:
                EmptyStateView(
                    systemImage: "clock.badge.exclamationmark",
                    title: "Nothing expiring soon",
                    message: "Secrets expiring within \(SecretLibraryStore.expiryWarningDays) days appear here.",
                    iconSize: 24
                )
            case .type(let type):
                EmptyStateView(
                    systemImage: type.symbol,
                    title: "No \(type.label.lowercased()) yet",
                    iconSize: 28,
                    buttonTitle: "Add \(type.singular)",
                    action: { appState.newSecret(type: type) }
                )
            case .all:
                EmptyStateView(
                    systemImage: nil,
                    title: "No secrets",
                    message: "Create one with ⌘N.",
                    iconSize: 34,
                    buttonTitle: "New Secret",
                    action: { appState.newSecret() }
                )
            }
        }
    }
}

private struct SecretRow: View {
    let secret: SecretSummary
    var isFavorite = false
    let subtitle: (text: String, tint: Color?)

    var body: some View {
        HStack(spacing: 9) {
            SecretTypeTile(type: secret.secretType, side: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(secret.title)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    EnvBadge(environment: secret.environment)
                    Text(subtitle.text)
                        .font(.caption)
                        .foregroundStyle(EmphasisStyle(
                            standard: subtitle.tint ?? Color.secondary,
                            emphasized: Color.white.opacity(0.85)
                        ))
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if isFavorite {
                Image(systemName: "star.fill")
                    .font(.system(size: 8))
                    .foregroundStyle(EmphasisStyle(
                        standard: Color(nsColor: .systemYellow),
                        emphasized: Color.white.opacity(0.9)
                    ))
            }
        }
        .padding(.vertical, 3)
    }
}

private struct EnvBadge: View {
    let environment: Environment

    // Dev is the default, so it stays quiet; staging and prod keep their colour.
    private var tint: Color {
        environment == .development ? Color.secondary : environment.tint
    }

    var body: some View {
        Text(environment.label.uppercased())
            .font(.system(size: 8, weight: .bold))
            .foregroundStyle(EmphasisStyle(
                standard: tint,
                emphasized: Color.white
            ))
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(
                Capsule().fill(EmphasisStyle(
                    standard: tint.opacity(0.14),
                    emphasized: Color.clear
                ))
            )
            .fixedSize()
    }
}
