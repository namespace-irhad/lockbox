import SwiftUI

struct SecretListView: View {
    @ObservedObject var appState: AppState

    var body: some View {
        Group {
            if appState.visibleSecrets.isEmpty {
                emptyState
            } else {
                List(
                    appState.visibleSecrets,
                    id: \.id,
                    selection: Binding(
                        get: { appState.selectedId },
                        set: { appState.requestSelect($0) }
                    )
                ) { secret in
                    SecretRow(secret: secret)
                        .tag(secret.id)
                        .contextMenu {
                            Button("Copy All") {
                                appState.copyAll(id: secret.id)
                            }
                            Button("Duplicate") {
                                appState.duplicate(id: secret.id)
                            }
                            Menu("Move to Folder") {
                                ForEach(appState.folders, id: \.self) { folder in
                                    Button(folder) {
                                        appState.moveToFolder(id: secret.id, folder: folder)
                                    }
                                    .disabled(folder == secret.project)
                                }
                                Divider()
                                Button("New Folder…") {
                                    if let name = MacAlerts.promptText(
                                        title: "New Folder",
                                        message: "Move “\(secret.title)” to:",
                                        initial: ""
                                    ) {
                                        appState.moveToFolder(id: secret.id, folder: name)
                                    }
                                }
                            }
                            Divider()
                            Button("Delete…", role: .destructive) {
                                appState.requestSelect(secret.id)
                                if appState.selectedId == secret.id {
                                    appState.deleteSelected()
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

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: appState.searchQuery.isEmpty ? "tray" : "magnifyingglass")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.tertiary)
            Text(appState.searchQuery.isEmpty ? "No secrets" : "No results")
                .font(.headline)
            Text(appState.searchQuery.isEmpty ? "Create one with ⌘N." : "Try a different search.")
                .font(.callout)
                .foregroundStyle(.secondary)
            if appState.searchQuery.isEmpty {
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
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(secret.secretType.tint.gradient)
                .frame(width: 30, height: 30)
                .overlay(
                    Image(systemName: secret.secretType.symbol)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                )
            VStack(alignment: .leading, spacing: 2) {
                Text(secret.title)
                    .lineLimit(1)
                Text(secret.project)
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

struct EnvBadge: View {
    let environment: Environment

    var body: some View {
        Text(environment.label.uppercased())
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(environment.tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(environment.tint.opacity(0.14)))
    }
}
