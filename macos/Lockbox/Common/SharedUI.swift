import SwiftUI

enum FieldLayout {
    static let nameColumnWidth: CGFloat = 148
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
                .animation(Motion.fade, value: focused)
        )
    }

    func prominentButtonStyle(isDefault: Bool = false) -> some View {
        modifier(ProminentWhenEnabled(isDefault: isDefault))
    }

    @ViewBuilder
    func focused(ifPresent binding: FocusState<Bool>.Binding?) -> some View {
        if let binding {
            focused(binding)
        } else {
            self
        }
    }
}

extension View {
    func rowHover(selected: Bool) -> some View {
        modifier(RowHover(selected: selected))
    }
}

private struct RowHover: ViewModifier {
    let selected: Bool
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(hovering && !selected ? 0.06 : 0))
                    .padding(.horizontal, -5)
                    .padding(.vertical, -2)
            )
            .animation(Motion.fade, value: hovering)
            .onHover { hovering = $0 }
    }
}

private struct ProminentWhenEnabled: ViewModifier {
    let isDefault: Bool
    @SwiftUI.Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        ZStack {
            if isEnabled {
                content
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(isDefault ? .defaultAction : nil)
            } else {
                content.buttonStyle(.bordered)
            }
        }
        .animation(Motion.fade, value: isEnabled)
    }
}

struct ErrorText: View {
    let message: String

    var body: some View {
        Label(message, systemImage: "exclamationmark.triangle.fill")
            .font(.callout)
            .foregroundStyle(Theme.production)
    }
}

struct EmptyStateView: View {
    let systemImage: String?
    let title: LocalizedStringKey
    var message: LocalizedStringKey?
    var iconSize: CGFloat = 24
    var buttonTitle: LocalizedStringKey?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: 10) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: iconSize, weight: .light))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.tertiary)
            } else {
                SealMark(width: 80, opacity: 0.4)
            }
            Text(title)
                .font(.headline)
                .multilineTextAlignment(.center)
            if let message {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 260)
            }
            if let buttonTitle, let action {
                Button(buttonTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .padding(.top, 4)
            }
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct CopyTextButton: View {
    @ObservedObject var clipboard: ClipboardService
    let mark: ClipboardService.Mark
    var title: String = String(localized: "Copy")
    var minWidth: CGFloat = 56
    let action: () -> Void

    var body: some View {
        let copied = clipboard.justCopied(mark)
        Button(action: action) {
            Text(copied ? String(localized: "Copied") : title)
                .frame(minWidth: minWidth)
                .contentTransition(.opacity)
                .animation(Motion.fade, value: copied)
        }
    }
}

struct PlaceholderTextEditor: View {
    @Binding var text: String
    var placeholder: String?
    var font: Font = .system(.body, design: .monospaced)
    var inset: CGFloat = 8
    var focus: FocusState<Bool>.Binding?

    var body: some View {
        ZStack(alignment: .topLeading) {
            editor
            if text.isEmpty, let placeholder {
                Text(placeholder)
                    .font(font)
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, inset + 5)
                    .padding(.vertical, inset)
                    .allowsHitTesting(false)
            }
        }
    }

    private var editor: some View {
        TextEditor(text: $text)
            .font(font)
            .scrollContentBackground(.hidden)
            .padding(inset)
            .focused(ifPresent: focus)
    }
}
