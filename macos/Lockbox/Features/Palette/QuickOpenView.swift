import SwiftUI

struct QuickOpenView: View {
    @ObservedObject var library: SecretLibraryStore
    let onSelect: (String) -> Void
    let onCopy: (String) -> Void
    let onCreate: (String) -> Void
    let onDismiss: () -> Void
    @State private var query = ""
    @State private var matchIds: Set<String>?
    @State private var highlighted = 0
    @FocusState private var focused: Bool

    private var matches: [SecretSummary] {
        library.quickMatches(matchIds)
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespaces)
    }

    var body: some View {
        let matches = self.matches
        VStack(spacing: 0) {
            PaletteSearchField(
                prompt: String(localized: "Jump to secret…"),
                query: $query,
                highlighted: $highlighted,
                matchCount: matches.count,
                focused: $focused,
                onReturn: { submit(matches, modifiers: $0) }
            )
            Divider()
            if !matches.isEmpty {
                PaletteResults(library: library, matches: matches, highlighted: highlighted) { secret in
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
        .onChange(of: query) { _, query in
            matchIds = library.searchIds(query)
        }
        .onReceive(library.$secrets) { _ in
            matchIds = library.searchIds(query)
        }
    }

    private func submit(_ matches: [SecretSummary], modifiers: EventModifiers) {
        if !matches.isEmpty {
            let id = matches[min(highlighted, matches.count - 1)].id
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
