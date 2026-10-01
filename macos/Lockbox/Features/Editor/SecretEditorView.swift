import SwiftUI

struct SecretEditorView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var editor: EditorStore
    @ObservedObject var library: SecretLibraryStore
    @ObservedObject var clipboard: ClipboardService
    @State private var optionHeld = false
    @State private var flagsMonitor: Any?
    @FocusState private var titleFocused: Bool

    private var usesTextEditor: Bool {
        editor.draft.secretType.usesTextEditor
    }

    private var isTrashed: Bool {
        library.selected?.deletedAt != nil
    }

    private var isArchived: Bool {
        library.selected?.archivedAt != nil
    }

    var body: some View {
        Group {
            if library.selected != nil {
                editorContent
            } else {
                emptyState
            }
        }
        .onChange(of: library.selected?.id) { _, _ in
            editor.showingHistory = false
            if editor.focusTitleOnNextLoad {
                editor.focusTitleOnNextLoad = false
                DispatchQueue.main.async { titleFocused = true }
            }
        }
        .onChange(of: titleFocused) { _, focused in
            guard focused else { return }
            DispatchQueue.main.async {
                guard titleFocused else { return }
                (NSApp.keyWindow?.firstResponder as? NSTextView)?.selectAll(nil)
            }
        }
        .onAppear {
            flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
                // Option chords type characters on many layouts, so ignore it while editing text.
                optionHeld = event.modifierFlags.contains(.option)
                    && !(NSApp.keyWindow?.firstResponder is NSTextView)
                return event
            }
        }
        .onReceive(
            NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)
        ) { _ in
            optionHeld = false
        }
        .sheet(isPresented: $editor.showingHistory) {
            if let id = library.selected?.id {
                HistorySheet(appState: appState, library: library, secretId: id)
            }
        }
        .onDisappear {
            if let flagsMonitor {
                NSEvent.removeMonitor(flagsMonitor)
                self.flagsMonitor = nil
            }
            optionHeld = false
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            SealMark(width: 80, opacity: 0.25)
            Text("No Secret Selected")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .contextMenu {
            NewSecretMenuItems(appState: appState)
        }
    }

    private var editorContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            if isTrashed {
                banner(
                    symbol: "trash",
                    text: "This secret is in the Trash.",
                    actionTitle: "Restore",
                    action: { appState.restoreFromTrash() }
                )
            } else if isArchived {
                banner(
                    symbol: "archivebox",
                    text: "This secret is archived.",
                    actionTitle: "Unarchive",
                    action: { appState.unarchiveSecret() }
                )
            } else if library.selectedChangedExternally {
                banner(
                    symbol: "exclamationmark.arrow.triangle.2.circlepath",
                    text: "This secret was changed elsewhere. Saving will overwrite those changes.",
                    actionTitle: "Load Latest",
                    action: { appState.discardChanges() }
                )
            }
            VStack(alignment: .leading, spacing: 12) {
                if let errorMessage = appState.errorMessage {
                    ErrorText(message: errorMessage)
                }
                header
                EditorMetadataSection(editor: editor, library: library)
                    .padding(.leading, 50)
                    .disabled(isTrashed)
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 14)
            .background(DitheredGradient(tint: editor.draft.secretType.tint))

            Divider()

            Group {
                if usesTextEditor {
                    VStack(alignment: .leading, spacing: 16) {
                        EditorDetailRows(editor: editor)
                            .id(library.selected?.id)
                        BodyEditorSection(
                            appState: appState,
                            editor: editor,
                            optionHeld: optionHeld,
                            updatedAt: library.selected?.updatedAt
                        )
                        .id(library.selected?.id)
                        DitheredRule(tint: editor.draft.secretType.tint)
                        notesSection
                        timestamps
                    }
                    .padding(24)
                    .frame(maxHeight: .infinity, alignment: .top)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) {
                            FieldsSection(
                                appState: appState,
                                editor: editor,
                                clipboard: clipboard,
                                optionHeld: optionHeld,
                                updatedAt: library.selected?.updatedAt
                            )
                            .id(library.selected?.id)
                            DitheredRule(tint: editor.draft.secretType.tint)
                            notesSection
                            timestamps
                        }
                        .padding(24)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .disabled(isTrashed)
        }
    }

    private func banner(
        symbol: String,
        text: LocalizedStringKey,
        actionTitle: LocalizedStringKey,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
            Text(text)
                .font(.callout)
            Spacer()
            Button(actionTitle, action: action)
                .controlSize(.small)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 10)
        .background(Color(nsColor: .quaternarySystemFill))
    }

    private var header: some View {
        HStack(spacing: 12) {
            SecretTypeTile(type: editor.draft.secretType, side: 38)
            TextField("Name", text: $editor.draft.title)
                .textFieldStyle(.plain)
                .font(.title2.weight(.semibold))
                .focused($titleFocused)
                .disabled(isTrashed)

            Spacer(minLength: 12)

            CopyTextButton(
                copied: clipboard.copiedAll,
                title: String(localized: "Copy All"),
                minWidth: 70
            ) {
                appState.copyAll()
            }
            .buttonStyle(.bordered)
            .disabled(!editor.canCopyAll)
            .help("Copy the whole secret")

            Button("Discard") { appState.discardChanges() }
                .buttonStyle(.bordered)
                .disabled(isTrashed || !editor.isDirty)

            saveButton

            MoreMenu(systemName: "ellipsis.circle", iconSize: 16, side: 28) {
                if isTrashed {
                    Button("Restore") {
                        appState.restoreFromTrash()
                    }
                    Divider()
                    Button("Delete Forever…", role: .destructive) {
                        appState.deleteSelected()
                    }
                } else {
                    Button {
                        appState.duplicate()
                    } label: {
                        Label("Duplicate", systemImage: "plus.square.on.square")
                    }
                    Button {
                        editor.showingHistory = true
                    } label: {
                        Label("History…", systemImage: "clock.arrow.circlepath")
                    }
                    Divider()
                    Button(role: .destructive, action: appState.deleteSelected) {
                        Label("Move to Trash", systemImage: "trash")
                    }
                }
            }
        }
    }

    private var notesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            EditorSectionHeader(title: String(localized: "Notes")) {
                EmptyView()
            }
            ZStack(alignment: .topLeading) {
                TextEditor(text: $editor.draft.notes)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .padding(6)
                if editor.draft.notes.isEmpty {
                    Text("Add notes…")
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 14)
                        .allowsHitTesting(false)
                }
            }
            .frame(minHeight: 64, maxHeight: 120)
            .bezel()
        }
    }

    private var timestamps: some View {
        Group {
            if let selected = library.selected {
                Text("Created \(DisplayDate.format(selected.createdAt))  ·  Updated \(DisplayDate.format(selected.updatedAt))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var saveButton: some View {
        let button = Button("Save") { appState.saveCurrentDraft() }.disabled(!editor.canSave)
        if editor.canSave {
            button.buttonStyle(.borderedProminent)
        } else {
            button.buttonStyle(.bordered)
        }
    }
}

struct EditorSectionHeader<Icons: View>: View {
    let title: String
    @ViewBuilder var icons: () -> Icons

    var body: some View {
        HStack(spacing: 2) {
            Text(title)
                .font(.caption.weight(.semibold))
                .tracking(0.4)
                .foregroundStyle(.secondary)
            Spacer()
            icons()
        }
        .frame(height: 22)
    }
}

/// The single text body of SSH keys and .env files. Reveal state resets with the view's identity.
struct BodyEditorSection: View {
    let appState: AppState
    @ObservedObject var editor: EditorStore
    let optionHeld: Bool
    let updatedAt: String?
    @State private var bodyRevealed = false
    @State private var bodyCopied = false
    @State private var revealTimer = AutoHide()
    @State private var copyTimer = AutoHide()
    @FocusState private var bodyFocused: Bool

    private var bodyMasked: Bool {
        editor.draft.bodyHidden && !bodyRevealed && !optionHeld && !bodyFocused
            && !editor.draft.body.isEmpty
    }

    private var maskedBody: String {
        let keepNames = editor.draft.secretType == .envFile
        return editor.draft.body
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { keepNames ? SecretMask.envLine(String($0)) : SecretMask.line(String($0)) }
            .joined(separator: "\n")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            EditorSectionHeader(title: editor.draft.secretType.bodyLabel) {
                MoreMenu {
                    Toggle("Hidden by default", isOn: $editor.draft.bodyHidden)
                }
            }

            Group {
                if bodyMasked {
                    Text(maskedBody)
                        .font(.system(.body, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineSpacing(2)
                        .lineLimit(8)
                        .padding(.horizontal, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(
                                    bodyCopied
                                        ? Color(nsColor: .selectedTextBackgroundColor)
                                        : .clear
                                )
                        )
                        .animation(.easeOut(duration: 0.2), value: bodyCopied)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 13)
                        .frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading)
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2, perform: copyBody)
                        .help("Double-click to copy · eye to reveal")
                        .accessibilityLabel(Text("Hidden"))
                        .accessibilityAction(named: Text("Copy"), copyBody)
                        .transition(.opacity)
                } else {
                    MonospacedTextEditor(
                        text: $editor.draft.body,
                        placeholder: editor.draft.secretType.bodyPlaceholder,
                        focus: $bodyFocused
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .frame(minHeight: 220)
                    .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.15), value: bodyMasked)
            .overlay(alignment: .topTrailing) {
                bodyControls.padding(6)
            }
            .bezel()
        }
        .onChange(of: updatedAt) { _, _ in
            if editor.draft.bodyHidden {
                hideBody()
            }
        }
        .onChange(of: bodyFocused) { _, focused in
            if focused {
                revealTimer.cancel()
            } else if bodyRevealed {
                scheduleBodyHide()
            }
        }
        .onDisappear {
            revealTimer.cancel()
            copyTimer.cancel()
        }
    }

    private var bodyControls: some View {
        HStack(spacing: 0) {
            if editor.draft.bodyHidden {
                RevealToggleButton(revealed: !bodyMasked, action: toggleBodyReveal)
            }
            CopyIconButton(copied: bodyCopied, action: copyBody)
        }
        .background(
            Color(nsColor: .textBackgroundColor).opacity(0.85),
            in: RoundedRectangle(cornerRadius: 5, style: .continuous)
        )
    }

    private func copyBody() {
        appState.copyTransient(editor.draft.body, label: editor.draft.secretType.bodyLabel)
        bodyCopied = true
        copyTimer.schedule(after: AutoHide.flashDuration) { bodyCopied = false }
    }

    private func toggleBodyReveal() {
        if !bodyMasked {
            hideBody()
            return
        }
        bodyRevealed = true
        scheduleBodyHide()
    }

    private func hideBody() {
        revealTimer.cancel()
        bodyRevealed = false
        bodyFocused = false
    }

    private func scheduleBodyHide() {
        revealTimer.schedule {
            if !bodyFocused, bodyRevealed {
                bodyRevealed = false
            }
        }
    }
}

/// Field rows for multi-field types. Reveal state resets with the view's identity.
struct FieldsSection: View {
    let appState: AppState
    @ObservedObject var editor: EditorStore
    @ObservedObject var clipboard: ClipboardService
    let optionHeld: Bool
    let updatedAt: String?
    @State private var revealedFieldId: UUID?
    @State private var focusedFieldId: UUID?
    @State private var expandedFieldId: UUID?
    @State private var largeTypeField: EditorField?
    @State private var showingPaste = false
    @State private var pasteText = ""
    @State private var revealTimer = AutoHide()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            EditorSectionHeader(title: String(localized: "Fields")) {
                FieldIconButton(systemName: "doc.on.clipboard", help: "Paste values…") {
                    let hasValues = editor.draft.fields.contains { !$0.value.isEmpty }
                    pasteText = hasValues ? EnvFormat.encode(editor.draft.fields) : ""
                    showingPaste = true
                }
            }

            VStack(spacing: 8) {
                EditorDetailRows(editor: editor)
                ForEach($editor.draft.fields) { $field in
                    VStack(spacing: 4) {
                        SecretFieldRow(
                            field: $field,
                            revealed: revealedFieldId == field.id,
                            holdReveal: optionHeld,
                            copied: clipboard.copiedFieldId == field.id,
                            countdown: clipboard.countdown(for: .field(field.id)),
                            onToggleReveal: { toggleReveal(field.id) },
                            onCopy: { appState.copyField(field) },
                            onExpand: { expandedFieldId = field.id },
                            onLargeType: { largeTypeField = field },
                            onRemove: {
                                editor.draft.fields.removeAll { $0.id == field.id }
                            },
                            onCopyText: {
                                appState.copyTransient($0, label: String(localized: "Password"))
                            },
                            onFocusChange: { focused in
                                handleFieldFocus(field.id, focused: focused)
                            }
                        )
                        if let config = TOTP.config(for: field) {
                            TOTPCodeRow(config: config) { code, isNext in
                                appState.copyTransient(
                                    code,
                                    label: isNext
                                        ? String(localized: "Next one-time code")
                                        : String(localized: "One-time code")
                                )
                            }
                        }
                    }
                }
            }

            Button {
                editor.draft.fields.append(EditorField(name: "", value: "", hidden: true))
            } label: {
                Label("Add Field", systemImage: "plus")
            }
            .buttonStyle(.borderless)
        }
        .onChange(of: updatedAt) { _, _ in
            revealTimer.cancel()
            revealedFieldId = nil
        }
        .onChange(of: editor.draft.fields.map(\.id)) { _, ids in
            if let id = expandedFieldId, !ids.contains(id) {
                expandedFieldId = nil
            }
        }
        .onDisappear {
            revealTimer.cancel()
        }
        .sheet(isPresented: Binding(
            get: { expandedFieldId != nil },
            set: { if !$0 { expandedFieldId = nil } }
        )) {
            if let id = expandedFieldId, let binding = fieldBinding(id) {
                FieldExpandSheet(
                    field: binding,
                    copied: clipboard.copiedFieldId == id,
                    onCopy: { appState.copyField(binding.wrappedValue) }
                )
            }
        }
        .sheet(isPresented: $showingPaste) {
            SecretTextSheet(
                text: $pasteText,
                copied: clipboard.copiedAll,
                onCopy: { appState.copyPlainText(pasteText) },
                onApply: {
                    editor.applyPastedText(pasteText)
                    showingPaste = false
                }
            )
        }
        .sheet(item: $largeTypeField) { field in
            LargeTypeSheet(name: field.displayName, value: field.value)
        }
    }

    /// Looks the field up by id on every access, so the binding survives reloads and reorders.
    private func fieldBinding(_ id: UUID) -> Binding<EditorField>? {
        guard let initial = editor.draft.fields.first(where: { $0.id == id }) else { return nil }
        return Binding(
            get: { editor.draft.fields.first { $0.id == id } ?? initial },
            set: { newValue in
                if let index = editor.draft.fields.firstIndex(where: { $0.id == id }) {
                    editor.draft.fields[index] = newValue
                }
            }
        )
    }

    private func toggleReveal(_ id: UUID) {
        revealTimer.cancel()
        if revealedFieldId == id {
            revealedFieldId = nil
            return
        }
        revealedFieldId = id
        scheduleFieldHide(id)
    }

    private func handleFieldFocus(_ id: UUID, focused: Bool) {
        if focused {
            focusedFieldId = id
            if revealedFieldId == id {
                revealTimer.cancel()
            }
        } else {
            if focusedFieldId == id {
                focusedFieldId = nil
            }
            if revealedFieldId == id {
                scheduleFieldHide(id)
            }
        }
    }

    private func scheduleFieldHide(_ id: UUID) {
        revealTimer.schedule {
            if revealedFieldId == id, focusedFieldId != id {
                revealedFieldId = nil
            }
        }
    }
}
