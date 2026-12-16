import SwiftUI

struct QuickAccessView: View {
    let appState: AppState
    @ObservedObject var library: SecretLibraryStore
    let onDismiss: () -> Void
    let onOpen: (String) -> Void
    @State private var query = ""
    @State private var matchIds: Set<String>?
    @State private var highlighted = 0
    @State private var nothingToCopy = false
    @FocusState private var focused: Bool

    var body: some View {
        let matches = library.quickMatches(matchIds)
        VStack(spacing: 0) {
            PaletteSearchField(
                prompt: String(localized: "Search secrets…"),
                query: $query,
                highlighted: $highlighted,
                matchCount: matches.count,
                focused: $focused,
                onReturn: { modifiers in
                    guard !matches.isEmpty else { return }
                    let secret = matches[min(highlighted, matches.count - 1)]
                    if modifiers.contains(.command) {
                        onOpen(secret.id)
                    } else {
                        copy(secret)
                    }
                }
            )
            Divider()
            if matches.isEmpty {
                PaletteMessage(text: query.isEmpty ? "No secrets yet" : "No matches for “\(query)”")
            } else {
                PaletteResults(library: library, matches: matches, highlighted: highlighted, onPick: copy)
                Divider()
                if nothingToCopy {
                    PaletteMessage(text: "Nothing to copy")
                } else {
                    PaletteKeyHints(hints: [("↩", "Copy"), ("⌘↩", "Open in Lockbox")])
                }
            }
        }
        .frame(width: 560)
        .paletteChrome()
        .onExitCommand(perform: onDismiss)
        .onAppear { focused = true }
        .onChange(of: query) { _, query in
            matchIds = library.searchIds(query)
            nothingToCopy = false
        }
        .onReceive(library.$secrets) { _ in
            matchIds = library.searchIds(query)
        }
        .onChange(of: highlighted) { _, _ in
            nothingToCopy = false
        }
    }

    private func copy(_ secret: SecretSummary) {
        if appState.copyPrimary(id: secret.id) {
            onDismiss()
        } else {
            nothingToCopy = true
        }
    }
}
