import SwiftUI

struct TOTPCodeRow: View {
    let config: TOTPConfig
    let onCopy: (String) -> Void
    @State private var copied = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let code = TOTP.code(config, at: context.date)
            let remaining = TOTP.secondsRemaining(config, at: context.date)
            HStack(spacing: 10) {
                Spacer()
                    .frame(width: 148)
                Image(systemName: "clock")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Text(formatted(code))
                    .font(.system(.title3, design: .monospaced).weight(.medium))
                ProgressView(value: Double(remaining), total: Double(config.period))
                    .progressViewStyle(.linear)
                    .frame(width: 44)
                    .tint(remaining <= 5 ? .red : .accentColor)
                Text("\(remaining)s")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(remaining <= 5 ? .red : .secondary)
                Button(copied ? String(localized: "Copied") : String(localized: "Copy Code")) {
                    onCopy(code)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        copied = false
                    }
                }
                .buttonStyle(.borderless)
                .font(.caption)
                Spacer()
            }
        }
    }

    private func formatted(_ code: String) -> String {
        guard code.count == 6 else { return code }
        return code.prefix(3) + " " + code.suffix(3)
    }
}

struct SecretFieldRow: View {
    @Binding var field: EditorField
    let revealed: Bool
    let copied: Bool
    let onToggleReveal: () -> Void
    let onCopy: () -> Void
    let onExpand: () -> Void
    let onRemove: () -> Void
    let onFocusChange: (Bool) -> Void
    @State private var hovering = false
    @FocusState private var valueFocused: Bool

    private var masked: Bool {
        field.hidden && !revealed && !field.value.isEmpty && !valueFocused
    }

    var body: some View {
        HStack(spacing: 8) {
            AdornedField {
                TextField("Name", text: $field.name)
            } trailing: {
                EmptyView()
            }
            .frame(width: 148)

            AdornedField {
                Group {
                    if masked {
                        Text(SecretMask.line(field.value))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .padding(.horizontal, 3)
                            .background(
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .fill(
                                        copied
                                            ? Color(nsColor: .selectedTextBackgroundColor)
                                            : .clear
                                    )
                            )
                            .animation(.easeOut(duration: 0.2), value: copied)
                            .padding(.horizontal, -3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2, perform: onCopy)
                            .help("Double-click to copy")
                    } else if field.hidden && !revealed {
                        SecureField("Value", text: $field.value)
                            .focused($valueFocused)
                    } else {
                        TextField("Value", text: $field.value)
                            .focused($valueFocused)
                    }
                }
                .font(.system(.body, design: .monospaced))
            } trailing: {
                FieldIconButton(
                    systemName: field.hidden ? "lock.fill" : "lock.open",
                    help: field.hidden ? "Hidden by default" : "Visible by default"
                ) {
                    field.hidden.toggle()
                }
                if field.hidden {
                    FieldIconButton(
                        systemName: revealed ? "eye.slash" : "eye",
                        help: revealed ? "Hide" : "Show",
                        action: onToggleReveal
                    )
                }
                FieldIconButton(
                    systemName: copied ? "checkmark" : "square.on.square",
                    help: "Copy",
                    action: onCopy
                )
                FieldIconButton(
                    systemName: "arrow.up.left.and.arrow.down.right",
                    help: "Expand",
                    action: onExpand
                )
                FieldIconButton(systemName: "xmark", help: "Remove", action: onRemove)
                    .opacity(hovering ? 1 : 0)
                    .allowsHitTesting(hovering)
            }
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity)
        .onHover { hovering = $0 }
        .onChange(of: valueFocused) { _, focused in
            onFocusChange(focused)
        }
    }
}

enum SecretMask {
    static func line(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return "" }
        return String(repeating: "•", count: min(max(trimmed.count, 6), 28))
    }
}

struct AdornedField<Field: View, Trailing: View>: View {
    @ViewBuilder var field: () -> Field
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 0) {
            field()
                .textFieldStyle(.plain)
                .padding(.leading, 8)
                .padding(.trailing, 4)
                .padding(.vertical, 5)
            trailing()
                .padding(.trailing, 4)
        }
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color(nsColor: .textBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.65), lineWidth: 1)
        )
    }
}

struct FieldIconButton: View {
    let systemName: String
    let help: LocalizedStringKey
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 11, weight: .medium))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(hovering ? Color.primary : Color.secondary)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { hovering = $0 }
    }
}
