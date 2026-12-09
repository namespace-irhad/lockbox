import SwiftUI

struct QuickAccessView: View {
    let appState: AppState
    @ObservedObject var library: SecretLibraryStore
    let onDismiss: () -> Void
    let onOpen: (String) -> Void
    @State private var query = ""
    @State private var highlighted = 0
    @FocusState private var focused: Bool

    private var matches: [SecretSummary] {
        library.quickMatches(query)
    }

    var body: some View {
        VStack(spacing: 0) {
            PaletteSearchField(
                prompt: String(localized: "Search secrets…"),
                query: $query,
                highlighted: $highlighted,
                matchCount: matches.count,
                focused: $focused,
                onReturn: { modifiers in
                    guard matches.indices.contains(highlighted) else { return }
                    let secret = matches[highlighted]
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
                PaletteResults(matches: matches, highlighted: highlighted, onPick: copy)
                Divider()
                PaletteKeyHints(hints: [("↩", "Copy"), ("⌘↩", "Open in Lockbox")])
            }
        }
        .frame(width: 560)
        .paletteChrome()
        .onExitCommand(perform: onDismiss)
        .onAppear { focused = true }
    }

    private func copy(_ secret: SecretSummary) {
        appState.copyPrimary(id: secret.id)
        onDismiss()
    }
}
