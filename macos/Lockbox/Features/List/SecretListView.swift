import SwiftUI

struct SecretListView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var library: SecretLibraryStore

    @State private var collapsedFolders: Set<String> = []
    @State private var dropTargetFolder: String?

    private var selection: Binding<String?> {
        Binding(
            get: { library.selectedId },
            set: { appState.requestSelect($0) }
        )
    }

    private var groups: [(name: String, secrets: [SecretSummary])] {
        let grouped = Dictionary(grouping: library.visibleSecrets, by: \.project)
        return grouped.keys
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
            .map { (name: $0, secrets: grouped[$0] ?? []) }
    }

    var body: some View {
        Group {
            if library.visibleSecrets.isEmpty {
                emptyState
                    .contentShape(Rectangle())
                    .contextMenu { newSecretMenuItems }
            } else if library.currentFolder != nil {
                List(selection: selection) {
                    ForEach(library.visibleSecrets, id: \.id) { secret in
                        row(secret)
                    }
                }
                .listStyle(.inset)
                .onDeleteCommand {
                    appState.deleteSelected()
                }
                .contextMenu { newSecretMenuItems }
            } else {
                List(selection: selection) {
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
                .listStyle(.inset)
                .onDeleteCommand {
                    appState.deleteSelected()
                }
                .contextMenu { newSecretMenuItems }
            }
        }
    }

    @ViewBuilder
    private var newSecretMenuItems: some View {
        Button("New Secret") {
            appState.newSecret()
        }
        Menu("New From Template") {
            ForEach(SecretType.all, id: \.self) { type in
                Button(type.singular) {
                    appState.newSecret(type: type)
                }
            }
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
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.tertiary)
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
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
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
        .dropDestination(for: String.self) { ids, _ in
            let known = ids.filter { id in
                library.secrets.contains { $0.id == id }
            }
            guard !known.isEmpty else { return false }
            for id in known {
                library.moveToFolder(id: id, folder: name)
            }
            return true
        } isTargeted: { over in
            if over {
                dropTargetFolder = name
            } else if dropTargetFolder == name {
                dropTargetFolder = nil
            }
        }
    }

    private func row(_ secret: SecretSummary) -> some View {
        SecretRow(secret: secret, isFavorite: library.isFavorite(secret.id))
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
                Button("Delete…", role: .destructive) {
                    appState.requestSelect(secret.id)
                    if library.selectedId == secret.id {
                        appState.deleteSelected()
                    }
                }
            }
    }

    @ViewBuilder
    private var emptyState: some View {
        if library.searchQuery.isEmpty, library.currentFolder != nil {
            EmptyStateView(
                systemImage: "folder",
                title: "Empty folder",
                message: "Create one with ⌘N.",
                iconSize: 24
            )
        } else if library.searchQuery.isEmpty, library.filter == .favorites {
            EmptyStateView(
                systemImage: "star",
                title: "No favorites",
                message: "Right-click a secret to add it.",
                iconSize: 24
            )
        } else if library.searchQuery.isEmpty {
            EmptyStateView(
                systemImage: "lock.shield",
                title: "No secrets",
                message: "Create one with ⌘N.",
                iconSize: 34,
                buttonTitle: "New Secret",
                action: { appState.newSecret() }
            )
        } else {
            EmptyStateView(
                systemImage: "magnifyingglass",
                title: "No results",
                message: "Try a different search."
            )
        }
    }
}

private struct SecretRow: View {
    let secret: SecretSummary
    var isFavorite = false

    var body: some View {
        HStack(spacing: 9) {
            SecretTypeTile(type: secret.secretType, side: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(secret.title)
                    .lineLimit(1)
                Text(secret.secretType.singular)
                    .font(.caption)
                    .foregroundStyle(EmphasisStyle(
                        standard: Color.secondary,
                        emphasized: Color.white.opacity(0.85)
                    ))
                    .lineLimit(1)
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
            EnvBadge(environment: secret.environment)
        }
        .padding(.vertical, 3)
    }
}

private struct EnvBadge: View {
    let environment: Environment

    var body: some View {
        Text(environment.label.uppercased())
            .font(.system(size: 8, weight: .bold))
            .foregroundStyle(EmphasisStyle(
                standard: environment.tint,
                emphasized: Color.white
            ))
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(
                Capsule().fill(EmphasisStyle(
                    standard: environment.tint.opacity(0.14),
                    emphasized: Color.clear
                ))
            )
    }
}
