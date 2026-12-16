import SwiftUI

struct SecretFieldRow: View {
    struct Actions {
        let toggleReveal: () -> Void
        let copy: () -> Void
        let expand: () -> Void
        let showLargeType: () -> Void
        let move: (Int) -> Void
        let remove: () -> Void
        let copyGenerated: (String) -> Void
        let focusChanged: (Bool) -> Void
    }

    @Binding var field: EditorField
    @ObservedObject var clipboard: ClipboardService
    let revealed: Bool
    let holdReveal: Bool
    let externalValueFocus: FocusState<Bool>.Binding?
    let focusesNameOnAppear: Bool
    let canMoveUp: Bool
    let canMoveDown: Bool
    let actions: Actions
    @State private var hovering = false
    @State private var showingGenerator = false
    @State private var strengthVisible = false
    @State private var reveals = 0
    @FocusState private var nameFocused: Bool
    @FocusState private var valueFocused: Bool
    @FocusState private var moreFocused: Bool
    @SwiftUI.Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled

    private var copyMark: ClipboardService.Mark {
        .field(field.id)
    }

    private var effectiveRevealed: Bool {
        revealed || (holdReveal && !valueFocused)
    }

    private var masked: Bool {
        field.hidden && !effectiveRevealed && !field.value.isEmpty && !valueFocused
    }

    private var showsColoredValue: Bool {
        field.hidden && !valueFocused && !field.value.isEmpty
    }

    private var showsStrength: Bool {
        field.hidden && valueFocused && !field.value.isEmpty
    }

    private var showsMoreMenu: Bool {
        hovering || valueFocused || showingGenerator || moreFocused || voiceOverEnabled
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                TextField("Name", text: $field.name)
                    .textFieldStyle(.plain)
                    .focused($nameFocused)
                    .foregroundStyle(.secondary)
                    .padding(.top, 5)
                    .padding(.bottom, field.exportedNameIfDifferent == nil ? 5 : 1)
                if let exportedName = field.exportedNameIfDifferent {
                    Text(verbatim: exportedName)
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help("Name used when this field is exported as an environment variable")
                }
            }
            .padding(.leading, 8)
            .frame(width: FieldLayout.nameColumnWidth, alignment: .leading)

            VStack(alignment: .leading, spacing: 4) {
                AdornedField {
                    valueView
                        .font(.system(.body, design: .monospaced))
                        .revealWipe(trigger: reveals)
                } trailing: {
                    trailingControls
                }
                .frame(maxWidth: .infinity)

                if strengthVisible {
                    strengthBar
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity)
        .onHover { hovering = $0 }
        .onAppear {
            guard focusesNameOnAppear else { return }
            DispatchQueue.main.async { nameFocused = true }
        }
        .onChange(of: valueFocused) { _, focused in
            actions.focusChanged(focused)
        }
        .onChange(of: showsStrength) { _, shows in
            withAnimation(Motion.snap) {
                strengthVisible = shows
            }
        }
    }

    @ViewBuilder
    private var fieldMenuItems: some View {
        Button {
            if field.hidden, !revealed {
                actions.toggleReveal()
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
            Button(action: actions.showLargeType) {
                Label("Large Type", systemImage: "textformat.size")
            }
        }
        Button(action: actions.expand) {
            Label("Expand", systemImage: "arrow.up.left.and.arrow.down.right")
        }
        Toggle("Hidden by Default", isOn: $field.hidden)
        Divider()
        Button {
            actions.move(-1)
        } label: {
            Label("Move Up", systemImage: "arrow.up")
        }
        .disabled(!canMoveUp)
        Button {
            actions.move(1)
        } label: {
            Label("Move Down", systemImage: "arrow.down")
        }
        .disabled(!canMoveDown)
        Divider()
        Button(role: .destructive, action: actions.remove) {
            Label("Remove", systemImage: "trash")
        }
    }

    @ViewBuilder
    private var valueView: some View {
        if masked {
            let copied = clipboard.justCopied(copyMark)
            Text(SecretMask.line(field.value))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .padding(.horizontal, 3)
                .background(
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(copied ? Color(nsColor: .selectedTextBackgroundColor) : .clear)
                )
                .animation(Motion.fade, value: copied)
                .padding(.horizontal, -3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture(count: 2, perform: actions.copy)
                .help("Double-click to copy")
                .contextMenu { fieldMenuItems }
                .accessibilityLabel(Text("\(field.displayName), hidden"))
                .accessibilityAction(named: Text("Copy"), actions.copy)
        } else if field.hidden && !effectiveRevealed {
            SecureField("Value", text: $field.value)
                .focused($valueFocused)
                .focused(ifPresent: externalValueFocus)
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
                    .focused(ifPresent: externalValueFocus)
                    .opacity(showsColoredValue ? 0 : 1)
            }
        }
    }

    private func toggleReveal() {
        if masked {
            reveals += 1
        }
        actions.toggleReveal()
    }

    private var trailingControls: some View {
        HStack(spacing: 0) {
            if field.hidden {
                RevealToggleButton(name: field.displayName, revealed: revealed, action: toggleReveal)
            }
            CopyIconButton(
                clipboard: clipboard,
                mark: copyMark,
                help: "Copy \(field.displayName)",
                action: actions.copy
            )
            MoreMenu {
                fieldMenuItems
            }
            .popover(isPresented: $showingGenerator, arrowEdge: .bottom) {
                PasswordGeneratorPopover(
                    clipboard: clipboard,
                    onUse: { generated in
                        field.value = generated
                        showingGenerator = false
                    },
                    onCopy: actions.copyGenerated
                )
            }
            .focused($moreFocused)
            .opacity(showsMoreMenu ? 1 : 0)
            .allowsHitTesting(showsMoreMenu)
        }
        .animation(Motion.fade, value: showsMoreMenu)
    }

    private var strengthBar: some View {
        let strength = PasswordStrength.assess(field.value)
        return HStack(spacing: 4) {
            StrengthSegments(strength: strength, segmentWidth: 32, height: 3)
            Text(strength.label)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .contentTransition(.opacity)
        }
        .animation(Motion.fade, value: strength)
        .padding(.leading, 2)
    }
}
