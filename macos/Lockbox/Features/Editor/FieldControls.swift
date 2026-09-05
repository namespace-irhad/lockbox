import SwiftUI

struct TOTPCodeRow: View {
    let config: TOTPConfig
    let onCopy: (String, Bool) -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let code = TOTP.code(config, at: context.date)
            let remaining = TOTP.secondsRemaining(config, at: context.date)
            let tint: Color = remaining <= 3 ? .red : (remaining <= 7 ? .orange : .accentColor)
            HStack(spacing: 8) {
                Image(systemName: "clock")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Text(formatted(code))
                    .font(.system(.title3, design: .monospaced).weight(.medium))
                    .contentTransition(.numericText())
                    .animation(.spring(duration: 0.35, bounce: 0.15), value: code)
                ZStack {
                    Circle()
                        .stroke(Color(nsColor: .quaternaryLabelColor), lineWidth: 2.5)
                    Circle()
                        .trim(from: 0, to: Double(remaining) / Double(config.period))
                        .stroke(tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.linear(duration: 1), value: remaining)
                }
                .frame(width: 16, height: 16)
                Text("\(remaining)s")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(remaining <= 7 ? tint : .secondary)
                    .contentTransition(.numericText(countsDown: true))
                    .animation(.snappy, value: remaining)
                CopyFlashButton(help: "Copy Code") {
                    let graceNext = remaining < 5
                    let fresh = graceNext
                        ? TOTP.code(config, at: context.date.addingTimeInterval(Double(config.period)))
                        : code
                    onCopy(fresh, graceNext)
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
    var holdReveal = false
    let copied: Bool
    let onToggleReveal: () -> Void
    let onCopy: () -> Void
    let onExpand: () -> Void
    let onLargeType: () -> Void
    let onRemove: () -> Void
    let onCopyText: (String) -> Void
    let onFocusChange: (Bool) -> Void
    @State private var hovering = false
    @State private var showingGenerator = false
    @FocusState private var valueFocused: Bool

    private var effectiveRevealed: Bool {
        revealed || (holdReveal && !valueFocused)
    }

    private var masked: Bool {
        field.hidden && !effectiveRevealed && !field.value.isEmpty && !valueFocused
    }

    private var showsColoredValue: Bool {
        field.hidden && !valueFocused && !field.value.isEmpty
    }

    @ViewBuilder
    private var fieldMenuItems: some View {
        Button {
            if field.hidden, !revealed {
                onToggleReveal()
            }
            DispatchQueue.main.async { valueFocused = true }
        } label: {
            Label("Edit", systemImage: "pencil")
        }
        if field.hidden {
            Button {
                showingGenerator = true
            } label: {
                Label("Generate Password", systemImage: "wand.and.stars")
            }
        }
        if !field.value.isEmpty {
            Button(action: onLargeType) {
                Label("Large Type", systemImage: "textformat.size")
            }
        }
        Button(action: onExpand) {
            Label("Expand", systemImage: "arrow.up.left.and.arrow.down.right")
        }
        Toggle("Hidden by default", isOn: $field.hidden)
        Divider()
        Button(role: .destructive, action: onRemove) {
            Label("Remove", systemImage: "trash")
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            AdornedField {
                TextField("Name", text: $field.name)
            } trailing: {
                EmptyView()
            }
            .frame(width: FieldLayout.nameColumnWidth)

            VStack(alignment: .leading, spacing: 4) {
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
                            .contextMenu { fieldMenuItems }
                    } else if field.hidden && !effectiveRevealed {
                        SecureField("Value", text: $field.value)
                            .focused($valueFocused)
                    } else {
                        ZStack(alignment: .leading) {
                            if showsColoredValue {
                                Text(SecretGlyphs.attributed(field.value))
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                    .allowsHitTesting(false)
                            }
                            TextField("Value", text: $field.value)
                                .focused($valueFocused)
                                .opacity(showsColoredValue ? 0 : 1)
                        }
                    }
                }
                .font(.system(.body, design: .monospaced))
                .animation(.easeInOut(duration: 0.12), value: masked)
            } trailing: {
                HStack(spacing: 0) {
                    if field.hidden {
                        RevealToggleButton(
                            revealed: effectiveRevealed,
                            action: onToggleReveal
                        )
                    }
                    CopyIconButton(copied: copied, action: onCopy)
                    MoreMenu {
                        fieldMenuItems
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
                .opacity(hovering || showingGenerator ? 1 : 0)
                .allowsHitTesting(hovering || showingGenerator)
                .animation(.easeOut(duration: 0.13), value: hovering)
            }
            .frame(maxWidth: .infinity)

            if field.hidden, valueFocused, !field.value.isEmpty {
                InlineStrengthBar(value: field.value)
            }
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

private struct InlineStrengthBar: View {
    let value: String

    var body: some View {
        let strength = PasswordStrength.assess(value)
        HStack(spacing: 4) {
            ForEach(0..<4, id: \.self) { index in
                Capsule()
                    .fill(
                        index < strength.filledSegments
                            ? strength.tint
                            : Color(nsColor: .quaternaryLabelColor)
                    )
                    .frame(width: 32, height: 3)
            }
            Text(strength.label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.leading, 2)
    }
}

struct PasswordGeneratorPopover: View {
    let onUse: (String) -> Void
    let onCopy: (String) -> Void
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
                CopyFlashButton(help: "Copy") {
                    onCopy(password)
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

struct MoreMenu<Content: View>: View {
    var systemName = "ellipsis"
    var iconSize: CGFloat = 11
    var side: CGFloat = 22
    @ViewBuilder var content: () -> Content

    var body: some View {
        Menu {
            content()
        } label: {
            Image(systemName: systemName)
                .font(.system(size: iconSize, weight: .medium))
                .foregroundStyle(Color.secondary)
                .frame(width: side, height: side)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("More")
    }
}

struct RevealToggleButton: View {
    let revealed: Bool
    let action: () -> Void

    var body: some View {
        FieldIconButton(
            systemName: revealed ? "eye.slash" : "eye",
            help: revealed ? "Hide" : "Show",
            action: action
        )
    }
}

struct CopyIconButton: View {
    let copied: Bool
    var help: LocalizedStringKey = "Copy"
    let action: () -> Void

    var body: some View {
        FieldIconButton(
            systemName: copied ? "checkmark" : "square.on.square",
            help: help,
            action: action
        )
    }
}

struct CopyFlashButton: View {
    let help: LocalizedStringKey
    let action: () -> Void
    @State private var copied = false

    var body: some View {
        CopyIconButton(copied: copied, help: help) {
            action()
            copied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + ClipboardService.flashSeconds) {
                copied = false
            }
        }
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
