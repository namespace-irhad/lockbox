import SwiftUI

struct QuickOpenView: View {
    @ObservedObject var library: SecretLibraryStore
    let onSelect: (String) -> Void
    let onDismiss: () -> Void
    @State private var query = ""
    @State private var highlighted = 0
    @FocusState private var focused: Bool

    private var matches: [SecretSummary] {
        let trimmed = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !trimmed.isEmpty else {
            return Array(library.secrets.prefix(8))
        }
        return Array(
            library.secrets
                .filter {
                    $0.title.lowercased().contains(trimmed)
                        || $0.project.lowercased().contains(trimmed)
                }
                .prefix(8)
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField(String(localized: "Jump to secret…"), text: $query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($focused)
                    .onSubmit(openHighlighted)
                    .onKeyPress(.downArrow) {
                        highlighted = min(highlighted + 1, max(matches.count - 1, 0))
                        return .handled
                    }
                    .onKeyPress(.upArrow) {
                        highlighted = max(highlighted - 1, 0)
                        return .handled
                    }
            }
            .padding(14)

            if matches.isEmpty {
                Divider()
                Text("No results")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(14)
            } else {
                Divider()
                VStack(spacing: 2) {
                    ForEach(Array(matches.enumerated()), id: \.element.id) { index, secret in
                        row(secret, isHighlighted: index == highlighted)
                            .onTapGesture {
                                onSelect(secret.id)
                            }
                    }
                }
                .padding(8)
            }
        }
        .frame(width: 440)
        .onAppear { focused = true }
        .onChange(of: query) { _, _ in
            highlighted = 0
        }
        .onExitCommand(perform: onDismiss)
    }

    private func row(_ secret: SecretSummary, isHighlighted: Bool) -> some View {
        HStack(spacing: 8) {
            if isHighlighted {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color.white.opacity(0.25))
                    .frame(width: 22, height: 22)
                    .overlay(
                        Image(systemName: secret.secretType.symbol)
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.white)
                    )
            } else {
                SecretTypeTile(type: secret.secretType, side: 22)
            }
            Text(secret.title)
                .lineLimit(1)
            Spacer(minLength: 8)
            Text(secret.project)
                .font(.caption)
                .foregroundStyle(isHighlighted ? Color.white.opacity(0.85) : Color.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .foregroundStyle(isHighlighted ? Color.white : Color.primary)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isHighlighted ? Color.accentColor : Color.clear)
        )
        .contentShape(Rectangle())
    }

    private func openHighlighted() {
        guard matches.indices.contains(highlighted) else { return }
        onSelect(matches[highlighted].id)
    }
}
