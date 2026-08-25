import SwiftUI

struct SecretEditorView: View {
    @ObservedObject var appState: AppState
    @State private var revealedFieldId: UUID?
    @State private var revealTask: Task<Void, Never>?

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
            revealTask?.cancel()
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
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var editor: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let errorMessage = appState.errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.red)
                }

                header
                metadata

                Divider()

                fieldsSection

                if let selected = appState.selected {
                    Text("Created \(DisplayDate.format(selected.createdAt))  ·  Updated \(DisplayDate.format(selected.updatedAt))")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .padding(.top, 8)
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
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
            if appState.isDraftDirty {
                Text("Edited")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.orange.opacity(0.14)))
            }

            Spacer(minLength: 12)

            Button(role: .destructive, action: appState.deleteSelected) {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("Delete Secret")

            Button("Save") {
                appState.saveCurrentDraft()
            }
            .buttonStyle(.borderedProminent)
            .disabled(
                appState.draftTitle.trimmingCharacters(in: .whitespaces).isEmpty
                    || !appState.isDraftDirty
            )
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

    private var fieldsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Fields")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            VStack(spacing: 8) {
                ForEach($appState.draftFields) { $field in
                    SecretFieldRow(
                        field: $field,
                        revealed: revealedFieldId == field.id,
                        copied: appState.copiedFieldId == field.id,
                        onToggleReveal: { toggleReveal(field.id) },
                        onCopy: { appState.copyField(field) },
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
