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
    @State private var heights = RowHeights<UUID>()
    @State private var drag: ReorderDrag<UUID>?
    private static let rowSpacing: CGFloat = 8

    var body: some View {
        let ids = editor.draft.fields.map(\.id)
        VStack(alignment: .leading, spacing: 10) {
            EditorSectionHeader(title: String(localized: "Fields"))

            VStack(spacing: Self.rowSpacing) {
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
                    .modifier(FieldDragHandle(
                        enabled: editor.canEditFields && ids.count > 1,
                        onDrag: { drag = ReorderDrag(id: field.id, translation: $0.translation.height) },
                        onDrop: { dropField(in: ids) },
                        onCancel: { withAnimation(Motion.snap) { drag = nil } }
                    ))
                    .measuringHeight(field.id, into: heights)
                    .liftedRow(drag?.id == field.id, outset: EdgeInsets(top: 4, leading: 26, bottom: 4, trailing: 8))
                    .offset(y: rowOffset(field.id, in: ids))
                    .animation(drag?.id == field.id ? nil : Motion.snap, value: rowOffset(field.id, in: ids))
                    .zIndex(drag?.id == field.id ? 1 : 0)
                    .transition(.rise)
                }
            }
            .animation(Motion.snap, value: ids)

            HStack(spacing: 16) {
                Button {
                    editor.addField()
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
        .onChange(of: ids) { _, ids in
            if let id = expandedFieldId, !ids.contains(id) {
                expandedFieldId = nil
            }
            if let id = drag?.id, !ids.contains(id) {
                drag = nil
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
            PasteSheet(clipboard: clipboard) { text in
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
            focusesNameOnAppear: id == editor.addedFieldId,
            canMoveUp: id != fields.first?.id,
            canMoveDown: id != fields.last?.id,
            actions: SecretFieldRow.Actions(
                toggleReveal: { reveal.toggle(id) },
                copy: { appState.copyField(current) },
                expand: { expandedFieldId = id },
                showLargeType: { largeTypeField = current },
                move: { offset in editor.draft.moveField(id: id, by: offset) },
                remove: { editor.draft.fields.removeAll { $0.id == id } },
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

    private func dropIndex(of drag: ReorderDrag<UUID>, in ids: [UUID]) -> Int? {
        guard let index = ids.firstIndex(of: drag.id) else { return nil }
        let rowHeights = heights.heights(of: ids, fallback: 0)
        return Reorder.dropIndex(moving: index, by: drag.translation, heights: rowHeights, spacing: Self.rowSpacing)
    }

    private func rowOffset(_ id: UUID, in ids: [UUID]) -> CGFloat {
        guard let drag,
              let from = ids.firstIndex(of: drag.id),
              let to = dropIndex(of: drag, in: ids),
              let index = ids.firstIndex(of: id)
        else { return 0 }
        if id == drag.id { return drag.translation }
        let gap = (heights[drag.id] ?? 0) + Self.rowSpacing
        return Reorder.offset(of: index, moving: from, to: to, gap: gap)
    }

    private func dropField(in ids: [UUID]) {
        guard let drag else { return }
        let destination = dropIndex(of: drag, in: ids)
        withAnimation(Motion.snap) {
            if let destination {
                editor.draft.moveField(id: drag.id, to: destination)
            }
            self.drag = nil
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

private struct FieldDragHandle: ViewModifier {
    let enabled: Bool
    let onDrag: (DragGesture.Value) -> Void
    let onDrop: () -> Void
    let onCancel: () -> Void
    @State private var hovering = false
    @State private var showsGrabCursor = false

    private var handleOpacity: Double {
        guard enabled else { return 0 }
        return hovering ? 1 : 0.4
    }

    func body(content: Content) -> some View {
        HStack(alignment: .top, spacing: 2) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.tertiary)
                .frame(width: 18, height: 28)
                .contentShape(Rectangle())
                .opacity(handleOpacity)
                .animation(Motion.fade, value: handleOpacity)
                .onHover(perform: setGrabCursor)
                .clickOrDrag(enabled: enabled, drag: onDrag, drop: onDrop, cancel: onCancel)
                .allowsHitTesting(enabled)
                .help("Drag to reorder")
                .accessibilityHidden(true)
            content
        }
        .onHover { hovering = $0 }
        .padding(.leading, -20)
        .onDisappear { setGrabCursor(false) }
    }

    private func setGrabCursor(_ shown: Bool) {
        guard shown != showsGrabCursor, !shown || enabled else { return }
        showsGrabCursor = shown
        if shown {
            NSCursor.openHand.push()
        } else {
            NSCursor.pop()
        }
    }
}
