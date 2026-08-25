import SwiftUI

struct SecretEditorView: View {
    @ObservedObject var appState: AppState
    @State private var revealedFieldId: UUID?
    @State private var expandedFieldId: UUID?
    @State private var showingPaste = false
    @State private var pasteText = ""
    @State private var revealTask: Task<Void, Never>?
    @FocusState private var titleFocused: Bool

    private var usesTextEditor: Bool {
        appState.draftType.usesTextEditor
    }

    var body: some View {
        Group {
            if appState.selected != nil {
                editor
            } else {
                emptyState
            }
        }
        .onChange(of: appState.selected?.id) { _, _ in
            revealedFieldId = nil
            expandedFieldId = nil
            showingPaste = false
            revealTask?.cancel()
            if appState.draftTitle == "New secret" {
                DispatchQueue.main.async { titleFocused = true }
            }
        }
        .sheet(isPresented: Binding(
            get: { expandedFieldId != nil },
            set: { if !$0 { expandedFieldId = nil } }
        )) {
            if let id = expandedFieldId,
               let index = appState.draftFields.firstIndex(where: { $0.id == id })
            {
                FieldExpandSheet(
                    field: $appState.draftFields[index],
                    copied: appState.copiedFieldId == id,
                    onCopy: { appState.copyField(appState.draftFields[index]) }
                )
            }
        }
        .sheet(isPresented: $showingPaste) {
            SecretTextSheet(
                text: $pasteText,
                copied: appState.copiedAll,
                onCopy: { appState.copyPlainText(pasteText) },
                onApply: {
                    appState.applyPastedText(pasteText)
                    showingPaste = false
                }
            )
        }
        .onDisappear {
            revealTask?.cancel()
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "lock.rectangle.stack")
                .font(.system(size: 38, weight: .light))
                .foregroundStyle(.tertiary)
            Text("Select a secret")
                .font(.headline)
            Text("Or create a new one with ⌘N.")
                .foregroundStyle(.secondary)
            Button("New Secret") {
                appState.newSecret()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 16) {
                if let errorMessage = appState.errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.red)
                }
                header
                metadata
            }
            .padding(.horizontal, 24)
            .padding(.top, 24)
            .padding(.bottom, 16)

            Divider()

            if usesTextEditor {
                bodyEditor
                    .padding(.horizontal, 24)
                    .padding(.top, 16)
                timestamps
                    .padding(.horizontal, 24)
                    .padding(.vertical, 12)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        fieldsSection
                        timestamps
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(appState.draftType.tint.gradient)
                .frame(width: 38, height: 38)
                .overlay(
                    Image(systemName: appState.draftType.symbol)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                )
            TextField("Name", text: $appState.draftTitle)
                .textFieldStyle(.plain)
                .font(.title2.weight(.semibold))
                .focused($titleFocused)
            if appState.isDraftDirty {
                Text("Edited")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.orange.opacity(0.14)))
            }

            Spacer(minLength: 12)

            Button(appState.copiedAll ? "Copied" : "Copy All") {
                appState.copyAll()
            }
            .buttonStyle(.bordered)
            .disabled(!appState.canCopyAll)
            .help("Copy the whole secret")

            Button(role: .destructive, action: appState.deleteSelected) {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("Delete Secret")

            if appState.isDraftDirty {
                Button("Save") {
                    appState.saveCurrentDraft()
                }
                .buttonStyle(.borderedProminent)
                .disabled(appState.draftTitle.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    private var metadata: some View {
        HStack(alignment: .top, spacing: 20) {
            metaColumn("Type") {
                Picker("Type", selection: $appState.draftType) {
                    ForEach(SecretType.all, id: \.self) { type in
                        Text(type.singular).tag(type)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .fixedSize()
            }
            metaColumn("Environment") {
                Picker("Environment", selection: $appState.draftEnvironment) {
                    Text("Dev").tag(Environment.development)
                    Text("Staging").tag(Environment.staging)
                    Text("Prod").tag(Environment.production)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 210)
            }
            metaColumn("Folder") {
                AdornedField {
                    TextField("Personal", text: $appState.draftProject)
                } trailing: {
                    EmptyView()
                }
                .frame(width: 170)
            }
            Spacer()
        }
    }

    private func metaColumn(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            content()
        }
    }

    private var timestamps: some View {
        Group {
            if let selected = appState.selected {
                Text("Created \(DisplayDate.format(selected.createdAt))  ·  Updated \(DisplayDate.format(selected.updatedAt))")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private var bodyBinding: Binding<String> {
        Binding(
            get: { appState.draftBody },
            set: { appState.draftBody = $0 }
        )
    }

    private var bodyEditor: some View {
        ZStack(alignment: .topLeading) {
            TextEditor(text: bodyBinding)
                .font(.system(.body, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(8)
            if appState.draftBody.isEmpty {
                Text(appState.draftType == .sshKey ? "Paste a private key…" : "Paste a .env file…")
                    .font(.system(.body, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 16)
                    .allowsHitTesting(false)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(nsColor: .textBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.65), lineWidth: 1)
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .frame(minHeight: 220)
    }

    private var fieldsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Fields")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Paste…") {
                    let hasValues = appState.draftFields.contains { !$0.value.isEmpty }
                    pasteText = hasValues ? EnvFormat.encode(appState.draftFields) : ""
                    showingPaste = true
                }
                .buttonStyle(.borderless)
            }

            VStack(spacing: 8) {
                ForEach($appState.draftFields) { $field in
                    SecretFieldRow(
                        field: $field,
                        revealed: revealedFieldId == field.id,
                        copied: appState.copiedFieldId == field.id,
                        onToggleReveal: { toggleReveal(field.id) },
                        onCopy: { appState.copyField(field) },
                        onExpand: { expandedFieldId = field.id },
                        onRemove: {
                            appState.draftFields.removeAll { $0.id == field.id }
                        }
                    )
                }
            }

            Button {
                appState.draftFields.append(EditorField(name: "", value: "", hidden: true))
            } label: {
                Label("Add Field", systemImage: "plus")
            }
            .buttonStyle(.borderless)
        }
    }

    private func toggleReveal(_ id: UUID) {
        revealTask?.cancel()
        if revealedFieldId == id {
            revealedFieldId = nil
            return
        }
        revealedFieldId = id
        revealTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            if !Task.isCancelled, revealedFieldId == id {
                revealedFieldId = nil
            }
        }
    }
}

private struct SecretFieldRow: View {
    @Binding var field: EditorField
    let revealed: Bool
    let copied: Bool
    let onToggleReveal: () -> Void
    let onCopy: () -> Void
    let onExpand: () -> Void
    let onRemove: () -> Void
    @State private var hovering = false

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
                    if field.hidden && !revealed {
                        SecureField("Value", text: $field.value)
                    } else {
                        TextField("Value", text: $field.value)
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
    }
}

private struct AdornedField<Field: View, Trailing: View>: View {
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

private struct FieldIconButton: View {
    let systemName: String
    let help: String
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

private struct SecretTextSheet: View {
    @Binding var text: String
    let copied: Bool
    let onCopy: () -> Void
    let onApply: () -> Void
    @SwiftUI.Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Text("Paste")
                    .font(.headline)
                Spacer()
                Button(copied ? "Copied" : "Copy") {
                    onCopy()
                }
                .disabled(text.isEmpty)
                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Button("Apply") {
                    onApply()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            ZStack(alignment: .topLeading) {
                TextEditor(text: $text)
                    .font(.system(.body, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .padding(8)
                if text.isEmpty {
                    Text("Paste a .env file, key, or any text…")
                        .font(.system(.body, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 16)
                        .allowsHitTesting(false)
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(nsColor: .textBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.65), lineWidth: 1)
            )
        }
        .padding(20)
        .frame(minWidth: 620, minHeight: 420)
    }
}

private struct FieldExpandSheet: View {
    @Binding var field: EditorField
    let copied: Bool
    let onCopy: () -> Void
    @SwiftUI.Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Text(field.name.isEmpty ? "Value" : field.name)
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                Button(copied ? "Copied" : "Copy") {
                    onCopy()
                }
                Button("Done") {
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
            TextEditor(text: $field.value)
                .font(.system(.body, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color(nsColor: .textBackgroundColor))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color(nsColor: .separatorColor).opacity(0.65), lineWidth: 1)
                )
        }
        .padding(20)
        .frame(minWidth: 560, minHeight: 380)
    }
}
