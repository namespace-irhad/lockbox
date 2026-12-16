import SwiftUI

struct PaletteSearchField: View {
    let prompt: String
    @Binding var query: String
    @Binding var highlighted: Int
    let matchCount: Int
    let focused: FocusState<Bool>.Binding
    let onReturn: (EventModifiers) -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField(prompt, text: $query)
                .textFieldStyle(.plain)
                .font(.title3)
                .focused(focused)
                .onKeyPress(keys: [.return], phases: .down) { press in
                    onReturn(press.modifiers)
                    return .handled
                }
                .onKeyPress(.downArrow) {
                    highlighted = min(highlighted + 1, max(matchCount - 1, 0))
                    return .handled
                }
                .onKeyPress(.upArrow) {
                    highlighted = max(highlighted - 1, 0)
                    return .handled
                }
        }
        .padding(14)
        .onChange(of: query) { _, _ in
            highlighted = 0
        }
    }
}

struct PaletteResults: View {
    @ObservedObject var library: SecretLibraryStore
    let matches: [SecretSummary]
    let highlighted: Int
    let onPick: (SecretSummary) -> Void
    @Namespace private var highlight

    var body: some View {
        let current = min(highlighted, matches.count - 1)
        VStack(spacing: 2) {
            ForEach(Array(matches.enumerated()), id: \.element.id) { index, secret in
                Button {
                    onPick(secret)
                } label: {
                    PaletteRow(
                        secret: secret,
                        spaceTint: library.usesSeveralSpaces ? library.spaceTint(secret.space) : nil,
                        isHighlighted: index == current,
                        highlight: highlight
                    )
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(index == current ? .isSelected : [])
            }
        }
        .padding(8)
    }
}

struct PaletteMessage: View {
    let text: LocalizedStringKey

    var body: some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .padding(14)
    }
}

struct PaletteKeyHints: View {
    let hints: [(key: String, label: LocalizedStringKey)]

    var body: some View {
        HStack(spacing: 14) {
            ForEach(hints, id: \.key) { hint in
                HStack(spacing: 4) {
                    Text(verbatim: hint.key)
                        .font(.caption.monospaced())
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(Color(nsColor: .quaternarySystemFill))
                        )
                    Text(hint.label)
                        .font(.caption)
                }
            }
            Spacer()
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }
}

private struct PaletteRow: View {
    let secret: SecretSummary
    let spaceTint: Color?
    let isHighlighted: Bool
    let highlight: Namespace.ID

    private var location: String {
        spaceTint == nil ? secret.folder : "\(secret.space) · \(secret.folder)"
    }

    var body: some View {
        HStack(spacing: 8) {
            SecretTypeTile(type: secret.secretType, side: 22, inverted: isHighlighted)
            Text(secret.title)
                .lineLimit(1)
            EnvBadge(environment: secret.environment)
                .environment(\.backgroundProminence, isHighlighted ? .increased : .standard)
            Spacer(minLength: 8)
            HStack(spacing: 5) {
                if let spaceTint {
                    Circle()
                        .fill(isHighlighted ? Color.white.opacity(0.9) : spaceTint)
                        .frame(width: 6, height: 6)
                }
                Text(verbatim: location)
                    .lineLimit(1)
            }
            .font(.caption)
            .foregroundStyle(isHighlighted ? Color.white.opacity(0.85) : Color.secondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .foregroundStyle(isHighlighted ? Color.white : Color.primary)
        .background {
            if isHighlighted {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color(nsColor: .selectedContentBackgroundColor))
                    .matchedGeometryEffect(id: "highlight", in: highlight)
            }
        }
        .animation(Motion.highlight, value: isHighlighted)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(verbatim: [secret.title, secret.secretType.singular, secret.environment.badgeLabel, location]
                .compactMap { $0 }
                .joined(separator: ", ")))
    }
}

extension View {
    func paletteChrome() -> some View {
        background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 1)
            )
    }
}
