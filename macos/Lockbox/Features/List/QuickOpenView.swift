import SwiftUI

struct QuickOpenView: View {
    @ObservedObject var library: SecretLibraryStore
    let onSelect: (String) -> Void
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
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField(String(localized: "Jump to secret…"), text: $query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($focused)
                    .onSubmit(submit)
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

            Divider()
            if !matches.isEmpty {
                VStack(spacing: 2) {
                    ForEach(Array(matches.enumerated()), id: \.element.id) { index, secret in
                        Button {
                            onSelect(secret.id)
                        } label: {
                            PaletteRow(secret: secret, isHighlighted: index == highlighted)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(index == highlighted ? .isSelected : [])
                    }
                }
                .padding(8)
            } else if trimmedQuery.isEmpty {
                Text("No results")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(14)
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
        .onChange(of: query) { _, _ in
            highlighted = 0
        }
        .onExitCommand(perform: onDismiss)
    }

    private func submit() {
        if matches.indices.contains(highlighted) {
            onSelect(matches[highlighted].id)
        } else if !trimmedQuery.isEmpty {
            onCreate(trimmedQuery)
        }
    }
}
