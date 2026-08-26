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
                            .padding(.top, index == 0 ? 0 : 8)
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
            withAnimation(.easeInOut(duration: 0.15)) {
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
                    .font(.system(size: 9.5))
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

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: library.searchQuery.isEmpty ? "tray" : "magnifyingglass")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.tertiary)
            Text(library.searchQuery.isEmpty ? String(localized: "No secrets") : String(localized: "No results"))
                .font(.headline)
            Text(library.searchQuery.isEmpty ? String(localized: "Create one with ⌘N.") : String(localized: "Try a different search."))
                .font(.callout)
                .foregroundStyle(.secondary)
            if library.searchQuery.isEmpty {
                Button("New Secret") {
                    appState.newSecret()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct SecretRow: View {
    let secret: SecretSummary

    var body: some View {
        HStack(spacing: 9) {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(secret.secretType.tint.gradient)
                .frame(width: 28, height: 28)
                .overlay(
                    Image(systemName: secret.secretType.symbol)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                )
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
