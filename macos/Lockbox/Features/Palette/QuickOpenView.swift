import SwiftUI

struct QuickOpenView: View {
    @ObservedObject var library: SecretLibraryStore
    let onSelect: (String) -> Void
    let onCopy: (String) -> Void
    let onCreate: (String) -> Void
    let onDismiss: () -> Void
    @State private var query = ""
    @State private var highlighted = 0
    @FocusState private var focused: Bool

    private var matches: [SecretSummary] {
        library.quickMatches(query)
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespaces)
    }

    var body: some View {
        VStack(spacing: 0) {
            PaletteSearchField(
                prompt: String(localized: "Jump to secret…"),
                query: $query,
                highlighted: $highlighted,
                matchCount: matches.count,
                focused: $focused,
                onReturn: submit
            )
            Divider()
            if !matches.isEmpty {
                PaletteResults(matches: matches, highlighted: highlighted) { secret in
                    onSelect(secret.id)
                }
                Divider()
                PaletteKeyHints(hints: [("↩", "Open"), ("⌘↩", "Copy")])
            } else if trimmedQuery.isEmpty {
                PaletteMessage(text: "No secrets yet")
            } else {
                Button {
                    onCreate(trimmedQuery)
                } label: {
                    Label("New secret named “\(trimmedQuery)”", systemImage: "plus")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(14)
            }
        }
        .frame(width: 440)
        .paletteChrome()
        .onAppear { focused = true }
        .onExitCommand(perform: onDismiss)
    }

    private func submit(_ modifiers: EventModifiers) {
        if matches.indices.contains(highlighted) {
            let id = matches[highlighted].id
            if modifiers.contains(.command) {
                onCopy(id)
            } else {
                onSelect(id)
            }
        } else if !trimmedQuery.isEmpty {
            onCreate(trimmedQuery)
        }
    }
}
