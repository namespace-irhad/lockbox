import SwiftUI

struct SecretEditorView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var editor: EditorStore
    @ObservedObject var library: SecretLibraryStore
    @ObservedObject var clipboard: ClipboardService
    @State private var revealedFieldId: UUID?
    @State private var focusedFieldId: UUID?
    @State private var expandedFieldId: UUID?
    @State private var largeTypeField: EditorField?
    @State private var optionHeld = false
    @State private var flagsMonitor: Any?
    @State private var showingPaste = false
    @State private var pasteText = ""
    @State private var revealTask: Task<Void, Never>?
    @State private var bodyRevealed = false
    @State private var bodyCopied = false
    @State private var bodyRevealTask: Task<Void, Never>?
    @FocusState private var titleFocused: Bool
    @FocusState private var bodyFocused: Bool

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
            revealedFieldId = nil
            expandedFieldId = nil
            largeTypeField = nil
            editor.showingHistory = false
            showingPaste = false
            revealTask?.cancel()
            bodyRevealed = false
            bodyRevealTask?.cancel()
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
                optionHeld = event.modifierFlags.contains(.option)
                return event
            }
        }
        .onReceive(
            NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)
        ) { _ in
            optionHeld = false
        }
        .onChange(of: bodyFocused) { _, focused in
            if focused {
                bodyRevealTask?.cancel()
            } else if bodyRevealed {
                scheduleBodyHide()
            }
        }
        .sheet(isPresented: Binding(
            get: { expandedFieldId != nil },
            set: { if !$0 { expandedFieldId = nil } }
        )) {
            if let id = expandedFieldId,
               let index = editor.draft.fields.firstIndex(where: { $0.id == id })
            {
                FieldExpandSheet(
                    field: $editor.draft.fields[index],
                    copied: clipboard.copiedFieldId == id,
                    onCopy: { appState.copyField(editor.draft.fields[index]) }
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
        .sheet(isPresented: $editor.showingHistory) {
            if let id = library.selected?.id {
                HistorySheet(appState: appState, secretId: id)
            }
        }
        .onDisappear {
            revealTask?.cancel()
            bodyRevealTask?.cancel()
            if let flagsMonitor {
                NSEvent.removeMonitor(flagsMonitor)
                self.flagsMonitor = nil
            }
            optionHeld = false
        }
    }

    private var emptyState: some View {
        Image(systemName: "lock.rectangle.stack")
            .font(.system(size: 46, weight: .light))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(.quaternary)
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
            }
            VStack(alignment: .leading, spacing: 16) {
                if let errorMessage = appState.errorMessage {
                    ErrorText(message: errorMessage)
                }
                header
                EditorMetadataSection(editor: editor, library: library)
                    .disabled(isTrashed)
            }
            .padding(.horizontal, 24)
            .padding(.top, 24)
            .padding(.bottom, 16)
            .background(
                LinearGradient(
                    colors: [editor.draft.secretType.tint.opacity(0.06), .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )

            Divider()

            Group {
                if usesTextEditor {
                    bodyEditor
                        .padding(.horizontal, 24)
                        .padding(.top, 16)
                    notesSection
                        .padding(.horizontal, 24)
                        .padding(.top, 12)
                    timestamps
                        .padding(.horizontal, 24)
                        .padding(.vertical, 12)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) {
                            fieldsSection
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
            if editor.isDirty {
                Text("Edited")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.orange.opacity(0.14)))
            }

            Spacer(minLength: 12)

            Button {
                appState.copyAll()
            } label: {
                Text(clipboard.copiedAll ? String(localized: "Copied") : String(localized: "Copy All"))
                    .frame(minWidth: 70)
            }
            .buttonStyle(.bordered)
            .disabled(!editor.canCopyAll)
            .help("Copy the whole secret")

            Menu {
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
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("More")

            if !isTrashed, editor.isDirty {
                Button("Save") {
                    appState.saveCurrentDraft()
                }
                .buttonStyle(.borderedProminent)
                .disabled(editor.draft.title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    private var notesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader(String(localized: "Notes")) {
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
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private var bodyMasked: Bool {
        editor.draft.bodyHidden && !bodyRevealed && !optionHeld && !bodyFocused
            && !editor.draft.body.isEmpty
    }

    private var maskedBody: String {
        editor.draft.body
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { SecretMask.line(String($0)) }
            .joined(separator: "\n")
    }

    private func copyBody() {
        appState.copyTransient(editor.draft.body, label: editor.draft.secretType.bodyLabel)
        bodyCopied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + ClipboardService.flashSeconds) {
            bodyCopied = false
        }
    }

    private func sectionHeader(
        _ title: String,
        @ViewBuilder icons: () -> some View
    ) -> some View {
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

    private var bodyEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader(editor.draft.secretType.bodyLabel) {
                FieldIconButton(
                    systemName: editor.draft.bodyHidden ? "lock.fill" : "lock.open",
                    help: editor.draft.bodyHidden ? "Hidden by default" : "Visible by default"
                ) {
                    editor.draft.bodyHidden.toggle()
                }
                if editor.draft.bodyHidden {
                    FieldIconButton(
                        systemName: bodyRevealed ? "eye.slash" : "eye",
                        help: bodyRevealed ? "Hide" : "Show",
                        action: toggleBodyReveal
                    )
                }
                FieldIconButton(
                    systemName: bodyCopied ? "checkmark" : "square.on.square",
                    help: "Copy",
                    action: copyBody
                )
            }

            Group {
                if bodyMasked {
                    ScrollView {
                        Text(maskedBody)
                            .font(.system(.body, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineSpacing(2)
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
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture(perform: copyBody)
                    .help("Click to copy · eye to reveal")
                    .transition(.opacity)
                } else {
                    MonospacedTextEditor(
                        text: $editor.draft.body,
                        placeholder: editor.draft.secretType.bodyPlaceholder,
                        focus: $bodyFocused
                    )
                    .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.15), value: bodyMasked)
            .bezel()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .frame(minHeight: 220)
        }
    }

    private func toggleBodyReveal() {
        bodyRevealTask?.cancel()
        if bodyRevealed {
            bodyRevealed = false
            return
        }
        bodyRevealed = true
        scheduleBodyHide()
    }

    private func scheduleBodyHide() {
        bodyRevealTask?.cancel()
        bodyRevealTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: FieldLayout.revealNanoseconds)
            if !Task.isCancelled, !bodyFocused, bodyRevealed {
                bodyRevealed = false
            }
        }
    }

    private var fieldsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(String(localized: "Fields")) {
                FieldIconButton(systemName: "doc.on.clipboard", help: "Paste values…") {
                    let hasValues = editor.draft.fields.contains { !$0.value.isEmpty }
                    pasteText = hasValues ? EnvFormat.encode(editor.draft.fields) : ""
                    showingPaste = true
                }
            }

            VStack(spacing: 8) {
                ForEach($editor.draft.fields) { $field in
                    VStack(spacing: 4) {
                        SecretFieldRow(
                            field: $field,
                            revealed: revealedFieldId == field.id,
                            holdReveal: optionHeld,
                            copied: clipboard.copiedFieldId == field.id,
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
    }

    private func toggleReveal(_ id: UUID) {
        revealTask?.cancel()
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
                revealTask?.cancel()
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
        revealTask?.cancel()
        revealTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: FieldLayout.revealNanoseconds)
            if !Task.isCancelled, revealedFieldId == id, focusedFieldId != id {
                revealedFieldId = nil
            }
        }
    }
}
