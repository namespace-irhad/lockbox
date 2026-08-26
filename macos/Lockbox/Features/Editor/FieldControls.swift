import SwiftUI

struct TOTPCodeRow: View {
    let config: TOTPConfig
    let onCopy: (String) -> Void
    @State private var copied = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let code = TOTP.code(config, at: context.date)
            let remaining = TOTP.secondsRemaining(config, at: context.date)
            HStack(spacing: 8) {
                Image(systemName: "clock")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Text(formatted(code))
                    .font(.system(.title3, design: .monospaced).weight(.medium))
                    .contentTransition(.numericText())
                    .animation(.spring(duration: 0.35, bounce: 0.15), value: code)
                ProgressView(value: Double(remaining), total: Double(config.period))
                    .progressViewStyle(.linear)
                    .frame(width: 44)
                    .tint(remaining <= 5 ? .red : .accentColor)
                Text("\(remaining)s")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(remaining <= 5 ? .red : .secondary)
                    .contentTransition(.numericText(countsDown: true))
                    .animation(.snappy, value: remaining)
                FieldIconButton(
                    systemName: copied ? "checkmark" : "square.on.square",
                    help: "Copy Code"
                ) {
                    onCopy(code)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + ClipboardService.flashSeconds) {
                        copied = false
                    }
                }
                Spacer()
            }
            .padding(.leading, FieldLayout.nameColumnWidth + 16)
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
    let onCopyText: (String) -> Void
    let onFocusChange: (Bool) -> Void
    @State private var hovering = false
    @State private var showingGenerator = false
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
            .frame(width: FieldLayout.nameColumnWidth)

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
                HStack(spacing: 0) {
                if field.hidden {
                    FieldIconButton(systemName: "wand.and.stars", help: "Generate Password") {
                        showingGenerator = true
                    }
                    .popover(isPresented: $showingGenerator, arrowEdge: .bottom) {
                        PasswordGeneratorPopover(
                            onUse: { generated in
                                field.value = generated
                                showingGenerator = false
                            },
                            onCopy: onCopyText
                        )
                    }
                }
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
                }
                .opacity(hovering || showingGenerator ? 1 : 0)
                .allowsHitTesting(hovering || showingGenerator)
                .animation(.easeOut(duration: 0.13), value: hovering)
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

struct PasswordGeneratorPopover: View {
    let onUse: (String) -> Void
    let onCopy: (String) -> Void
    @State private var copied = false
    @AppStorage("generatorLength") private var length = 24
    @AppStorage("generatorUpper") private var upper = true
    @AppStorage("generatorDigits") private var digits = true
    @AppStorage("generatorSymbols") private var symbols = true
    @State private var password = ""

    private var poolSize: Int {
        26 + (upper ? 26 : 0) + (digits ? 10 : 0) + (symbols ? 26 : 0)
    }

    private var entropyBits: Int {
        Int(Double(length) * log2(Double(poolSize)))
    }

    private var entropyTint: Color {
        if entropyBits < 64 { return .red }
        if entropyBits < 96 { return .orange }
        return .green
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 6) {
                Text(password)
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentTransition(.opacity)
                    .animation(.spring(duration: 0.35, bounce: 0.15), value: password)
                FieldIconButton(
                    systemName: copied ? "checkmark" : "square.on.square",
                    help: "Copy"
                ) {
                    onCopy(password)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + ClipboardService.flashSeconds) {
                        copied = false
                    }
                }
                FieldIconButton(
                    systemName: "arrow.clockwise",
                    help: "Regenerate",
                    action: regenerate
                )
            }
            .padding(.leading, 10)
            .padding(.trailing, 4)
            .padding(.vertical, 8)
            .bezel(cornerRadius: 6)

            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: min(Double(entropyBits) / 128, 1))
                    .tint(entropyTint)
                Text("About \(entropyBits) bits of entropy")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
                    .animation(.snappy, value: entropyBits)
            }

            HStack(spacing: 8) {
                Text("Length")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Slider(value: lengthBinding, in: 8...64, step: 1)
                Text("\(length)")
                    .font(.caption.monospacedDigit())
                    .frame(width: 24, alignment: .trailing)
            }

            HStack(spacing: 14) {
                Toggle("A–Z", isOn: $upper)
                Toggle("0–9", isOn: $digits)
                Toggle("!#$", isOn: $symbols)
                Spacer()
                Button("Use Password") {
                    onUse(password)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .toggleStyle(.checkbox)
            .font(.callout)
        }
        .padding(14)
        .frame(width: 340)
        .onAppear(perform: regenerate)
        .onChange(of: length) { _, _ in regenerate() }
        .onChange(of: upper) { _, _ in regenerate() }
        .onChange(of: digits) { _, _ in regenerate() }
        .onChange(of: symbols) { _, _ in regenerate() }
    }

    private var lengthBinding: Binding<Double> {
        Binding(
            get: { Double(length) },
            set: { length = Int($0) }
        )
    }

    private func regenerate() {
        password = generatePassword(
            length: UInt32(clamping: length),
            upper: upper,
            digits: digits,
            symbols: symbols
        )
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
        .bezel(cornerRadius: 6)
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
