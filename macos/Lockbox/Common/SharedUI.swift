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

struct CopyToastView: View {
    let toast: ClipboardService.Toast
    @State private var remaining: CGFloat = 1

    private var message: String {
        if let label = toast.label, !label.isEmpty {
            return String(localized: "\(label) copied")
        }
        return String(localized: "Copied")
    }

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
            Text(message)
                .fontWeight(.medium)
            if toast.clearSeconds > 0 {
                Text("·")
                    .foregroundStyle(.tertiary)
                Text("Clears in \(toast.clearSeconds)s")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.callout)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: Capsule())
        .overlay(alignment: .bottom) {
            if toast.clearSeconds > 0 {
                Rectangle()
                    .fill(Color.accentColor.opacity(0.55))
                    .frame(height: 2)
                    .scaleEffect(x: remaining, y: 1, anchor: .leading)
                    .padding(.horizontal, 14)
            }
        }
        .clipShape(Capsule())
        .overlay(
            Capsule().strokeBorder(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.18), radius: 12, y: 4)
        .onAppear {
            guard toast.clearSeconds > 0 else { return }
            withAnimation(.linear(duration: Double(toast.clearSeconds))) {
                remaining = 0
            }
        }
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

struct EmphasisStyle: ShapeStyle {
    let standard: AnyShapeStyle
    let emphasized: AnyShapeStyle

    init(standard: some ShapeStyle, emphasized: some ShapeStyle) {
        self.standard = AnyShapeStyle(standard)
        self.emphasized = AnyShapeStyle(emphasized)
    }

    func resolve(in environment: EnvironmentValues) -> AnyShapeStyle {
        environment.backgroundProminence == .increased ? emphasized : standard
    }
}

struct SecretTypeTile: View {
    let type: SecretType
    let side: CGFloat
    var inverted = false

    var body: some View {
        RoundedRectangle(cornerRadius: side * 0.22, style: .continuous)
            .fill(
                inverted
                    ? AnyShapeStyle(Color.clear)
                    : AnyShapeStyle(EmphasisStyle(
                        standard: type.tint.opacity(0.16),
                        emphasized: Color.clear
                    ))
            )
            .frame(width: side, height: side)
            .overlay(
                Image(systemName: type.symbol)
                    .font(.system(size: side * 0.42, weight: .semibold))
                    .foregroundStyle(
                        inverted
                            ? AnyShapeStyle(Color.white)
                            : AnyShapeStyle(EmphasisStyle(
                                standard: type.tint,
                                emphasized: Color.white
                            ))
                    )
            )
    }
}

struct MonogramTile: View {
    let title: String
    let type: SecretType
    let side: CGFloat
    var inverted = false

    private var initials: String {
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        let words = trimmed.split(separator: " ").prefix(2)
        if words.count >= 2 {
            return words.compactMap { $0.first.map(String.init) }.joined().uppercased()
        }
        return String(trimmed.prefix(2)).uppercased()
    }

    var body: some View {
        if initials.isEmpty {
            SecretTypeTile(type: type, side: side, inverted: inverted)
        } else {
            RoundedRectangle(cornerRadius: side * 0.22, style: .continuous)
                .fill(
                    inverted
                        ? AnyShapeStyle(Color.clear)
                        : AnyShapeStyle(EmphasisStyle(
                            standard: type.tint.opacity(0.16),
                            emphasized: Color.clear
                        ))
                )
                .frame(width: side, height: side)
                .overlay(
                    Text(initials)
                        .font(.system(size: side * 0.36, weight: .semibold, design: .rounded))
                        .foregroundStyle(
                            inverted
                                ? AnyShapeStyle(Color.white)
                                : AnyShapeStyle(EmphasisStyle(
                                    standard: type.tint,
                                    emphasized: Color.white
                                ))
                        )
                )
        }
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
