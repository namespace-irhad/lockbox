import SwiftUI

struct SecretListView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var library: SecretLibraryStore

    @State private var collapsedFolders: Set<String> = []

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
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowSeparator(.hidden)
        .selectionDisabled()
    }

    private func row(_ secret: SecretSummary) -> some View {
        SecretRow(secret: secret)
            .tag(secret.id)
            .listRowSeparator(.hidden)
            .contextMenu {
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

    var body: some View {
        HStack(spacing: 9) {
            SecretTypeTile(type: secret.secretType, side: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(secret.title)
                    .lineLimit(1)
                Text(secret.secretType.singular)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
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
            .foregroundStyle(environment.tint)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(Capsule().fill(environment.tint.opacity(0.14)))
    }
}
