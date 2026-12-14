import SwiftUI

struct FieldsSection: View {
    let appState: AppState
    @ObservedObject var editor: EditorStore
    let clipboard: ClipboardService
    let optionHeld: Bool
    let updatedAt: String?
    let firstValueFocus: FocusState<Bool>.Binding
    @StateObject private var reveal = TimedReveal<UUID>()
    @State private var expandedFieldId: UUID?
    @State private var largeTypeField: EditorField?

    private var pasteSheetSeed: String {
        let hasValues = editor.draft.fields.contains { !$0.value.isEmpty }
        return hasValues ? EnvFormat.encode(editor.draft.fields) : ""
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            EditorSectionHeader(title: String(localized: "Fields"))

            VStack(spacing: 8) {
                EditorDetailRows(editor: editor)
                ForEach(editor.draft.fields) { field in
                    let config = field.totpConfig
                    VStack(spacing: 4) {
                        fieldRow(liveFieldBinding(field))
                        if let config {
                            oneTimeCodeRow(config, fieldId: field.id)
                                .transition(.opacity)
                        }
                    }
                    .animation(Motion.snap, value: config != nil)
                    .transition(.rise)
                }
            }
            .animation(Motion.snap, value: editor.draft.fields.map(\.id))

            HStack(spacing: 16) {
                Button {
                    withAnimation(Motion.snap) { editor.addField() }
                } label: {
                    Label("Add Field", systemImage: "plus")
                }
                Button {
                    editor.showingPaste = true
                } label: {
                    Label("Paste .env…", systemImage: "doc.on.clipboard")
                }
                .help("Paste KEY=value lines to fill the fields. ⌘V in a field does the same.")
            }
            .buttonStyle(.borderless)
        }
        .interceptingEnvPaste { text in
            editor.canEditFields && editor.isEditingFieldValue && editor.draft.mergePastedEnvLines(text)
        }
        .onChange(of: updatedAt) { _, _ in
            reveal.hide()
        }
        .onChange(of: editor.draft.fields.map(\.id)) { _, ids in
            if let id = expandedFieldId, !ids.contains(id) {
                expandedFieldId = nil
            }
        }
        .sheet(isPresented: Binding(
            get: { expandedFieldId != nil },
            set: { if !$0 { expandedFieldId = nil } }
        )) {
            if let field = editor.draft.fields.first(where: { $0.id == expandedFieldId }) {
                let binding = liveFieldBinding(field)
                FieldExpandSheet(field: binding, clipboard: clipboard) {
                    appState.copyField(binding.wrappedValue)
                }
            }
        }
        .sheet(isPresented: $editor.showingPaste) {
            PasteSheet(clipboard: clipboard, text: pasteSheetSeed) { text in
                appState.copyText(text, mark: .pastedText)
            } onApply: { text in
                editor.draft.applyPastedText(text)
                editor.showingPaste = false
            }
        }
        .sheet(item: $largeTypeField) { field in
            LargeTypeSheet(name: field.displayName, value: field.value)
        }
    }

    private func fieldRow(_ field: Binding<EditorField>) -> some View {
        let current = field.wrappedValue
        let id = current.id
        let fields = editor.draft.fields
        return SecretFieldRow(
            field: field,
            clipboard: clipboard,
            revealed: reveal.isRevealed(id),
            holdReveal: optionHeld,
            externalValueFocus: id == fields.first?.id ? firstValueFocus : nil,
            canMoveUp: id != fields.first?.id,
            canMoveDown: id != fields.last?.id,
            actions: SecretFieldRow.Actions(
                toggleReveal: { reveal.toggle(id) },
                copy: { appState.copyField(current) },
                expand: { expandedFieldId = id },
                showLargeType: { largeTypeField = current },
                move: { offset in withAnimation(Motion.snap) { editor.draft.moveField(id: id, by: offset) } },
                remove: { withAnimation(Motion.snap) { editor.draft.fields.removeAll { $0.id == id } } },
                copyGenerated: {
                    appState.copyText($0, label: String(localized: "Password"), mark: .generatedPassword)
                },
                focusChanged: { focused in
                    reveal.setFocused(focused, on: id)
                    editor.setFieldFocused(focused, id: id)
                }
            )
        )
    }

    private func oneTimeCodeRow(_ config: TOTPConfig, fieldId: UUID) -> some View {
        let mark = ClipboardService.Mark.oneTimeCode(fieldId)
        return TOTPCodeRow(config: config, clipboard: clipboard, copyMark: mark) { code, isNext in
            appState.copyOneTimeCode(code, isNext: isNext, mark: mark)
        }
    }

    private func liveFieldBinding(_ initial: EditorField) -> Binding<EditorField> {
        let id = initial.id
        return Binding(
            get: { editor.draft.fields.first { $0.id == id } ?? initial },
            set: { newValue in
                if let index = editor.draft.fields.firstIndex(where: { $0.id == id }) {
                    editor.draft.fields[index] = newValue
                }
            }
        )
    }
}
