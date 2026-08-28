import SwiftUI

struct QuickOpenView: View {
    @ObservedObject var library: SecretLibraryStore
    let onSelect: (String) -> Void
    let onDismiss: () -> Void
    @State private var query = ""
    @State private var highlighted = 0
    @FocusState private var focused: Bool

    private var matches: [SecretSummary] {
        library.quickMatches(query)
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
                        PaletteRow(secret: secret, isHighlighted: index == highlighted)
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

    private func openHighlighted() {
        guard matches.indices.contains(highlighted) else { return }
        onSelect(matches[highlighted].id)
    }
}
