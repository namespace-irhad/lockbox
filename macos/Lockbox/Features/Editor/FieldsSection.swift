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
    @State private var heights: [UUID: CGFloat] = [:]
    @State private var drag: FieldDrag?
    @State private var escapeMonitor: Any?
    @State private var dragCancelled = false
    private static let rowSpacing: CGFloat = 8
    private static let escapeKeyCode: UInt16 = 53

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
                        onDrag: { dragField(field.id, by: $0) },
                        onDrop: { dropField(in: ids) }
                    ))
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heights[field.id] = $0 }
                    .modifier(LiftedRow(lifted: drag?.id == field.id))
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
                stopWatchingEscape()
                drag = nil
            }
        }
        .onDisappear(perform: stopWatchingEscape)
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

    private func dropIndex(of drag: FieldDrag, in ids: [UUID]) -> Int? {
        guard let index = ids.firstIndex(of: drag.id) else { return nil }
        let rowHeights = ids.map { heights[$0] ?? 0 }
        return Draft.dropIndex(moving: index, by: drag.translation, heights: rowHeights, spacing: Self.rowSpacing)
    }

    private func rowOffset(_ id: UUID, in ids: [UUID]) -> CGFloat {
        guard let drag,
              let from = ids.firstIndex(of: drag.id),
              let to = dropIndex(of: drag, in: ids),
              let index = ids.firstIndex(of: id)
        else { return 0 }
        if id == drag.id { return drag.translation }
        let gap = (heights[drag.id] ?? 0) + Self.rowSpacing
        if from < index && index <= to { return -gap }
        if to <= index && index < from { return gap }
        return 0
    }

    private func dragField(_ id: UUID, by translation: CGFloat) {
        guard !dragCancelled else { return }
        if drag == nil {
            watchEscape()
        }
        drag = FieldDrag(id: id, translation: translation)
    }

    private func dropField(in ids: [UUID]) {
        stopWatchingEscape()
        dragCancelled = false
        guard let drag else { return }
        let destination = dropIndex(of: drag, in: ids)
        withAnimation(Motion.snap) {
            if let destination {
                editor.draft.moveField(id: drag.id, to: destination)
            }
            self.drag = nil
        }
    }

    private func watchEscape() {
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.keyCode == Self.escapeKeyCode else { return event }
            MainActor.assumeIsolated {
                dragCancelled = true
                stopWatchingEscape()
                withAnimation(Motion.snap) { drag = nil }
            }
            return nil
        }
    }

    private func stopWatchingEscape() {
        if let escapeMonitor {
            NSEvent.removeMonitor(escapeMonitor)
        }
        escapeMonitor = nil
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

private struct FieldDrag {
    let id: UUID
    let translation: CGFloat
}

private struct FieldDragHandle: ViewModifier {
    let enabled: Bool
    let onDrag: (CGFloat) -> Void
    let onDrop: () -> Void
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
                .gesture(
                    DragGesture(minimumDistance: 2, coordinateSpace: .global)
                        .onChanged { onDrag($0.translation.height) }
                        .onEnded { _ in onDrop() }
                )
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

private struct LiftedRow: ViewModifier {
    let lifted: Bool

    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(.background)
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.primary.opacity(0.06))
                            .strokeBorder(Color.primary.opacity(0.1))
                    }
                    .shadow(color: .black.opacity(0.35), radius: 12, y: 5)
                    .padding(.leading, -26)
                    .padding(.trailing, -8)
                    .padding(.vertical, -4)
                    .opacity(lifted ? 1 : 0)
            }
            .scaleEffect(lifted ? 1.01 : 1)
            .animation(Motion.snap, value: lifted)
    }
}
