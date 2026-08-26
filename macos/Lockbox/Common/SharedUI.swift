import SwiftUI

enum FieldLayout {
    static let nameColumnWidth: CGFloat = 148
    static let revealNanoseconds: UInt64 = 10_000_000_000
}

extension View {
    func bezel(cornerRadius: CGFloat = 8, focused: Bool = false) -> some View {
        background(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(Color(nsColor: .textBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(
                    focused
                        ? Color.accentColor.opacity(0.7)
                        : Color(nsColor: .separatorColor).opacity(0.65),
                    lineWidth: focused ? 1.5 : 1
                )
        )
    }
}

struct ErrorText: View {
    let message: String

    var body: some View {
        Label(message, systemImage: "exclamationmark.triangle.fill")
            .font(.callout)
            .foregroundStyle(.red)
    }
}

struct SecretTypeTile: View {
    let type: SecretType
    let side: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: side * 0.22, style: .continuous)
            .fill(type.tint.opacity(0.16))
            .frame(width: side, height: side)
            .overlay(
                Image(systemName: type.symbol)
                    .font(.system(size: side * 0.42, weight: .semibold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(type.tint)
            )
    }
}

struct EmptyStateView: View {
    let systemImage: String
    let title: LocalizedStringKey
    let message: LocalizedStringKey
    var iconSize: CGFloat = 28
    var buttonTitle: LocalizedStringKey?
    var prominentButton = true
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: iconSize, weight: .light))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.tertiary)
            Text(title)
                .font(.headline)
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
            if let buttonTitle, let action {
                Group {
                    if prominentButton {
                        Button(buttonTitle, action: action)
                            .buttonStyle(.borderedProminent)
                    } else {
                        Button(buttonTitle, action: action)
                            .buttonStyle(.bordered)
                    }
                }
                .controlSize(.small)
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct MonospacedTextEditor: View {
    @Binding var text: String
    var placeholder: String?
    var focus: FocusState<Bool>.Binding?

    var body: some View {
        ZStack(alignment: .topLeading) {
            editorView
            if text.isEmpty, let placeholder {
                Text(placeholder)
                    .font(.system(.body, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 16)
                    .allowsHitTesting(false)
            }
        }
    }

    @ViewBuilder
    private var editorView: some View {
        let base = TextEditor(text: $text)
            .font(.system(.body, design: .monospaced))
            .scrollContentBackground(.hidden)
            .padding(8)
        if let focus {
            base.focused(focus)
        } else {
            base
        }
    }
}
