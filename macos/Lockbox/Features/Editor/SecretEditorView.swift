import SwiftUI

struct SecretEditorView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var editor: EditorStore
    @ObservedObject var library: SecretLibraryStore
    let clipboard: ClipboardService
    @State private var optionHeld = false
    @State private var flagsMonitor: Any?
    @FocusState private var titleFocused: Bool
    @FocusState private var firstValueFocused: Bool
    @FocusState private var notesFocused: Bool

    private var isTrashed: Bool {
        library.selected?.isTrashed == true
    }

    private var isArchived: Bool {
        library.selected?.isArchived == true
    }

    private var sectionIdentity: [String?] {
        [library.selected?.id, String(editor.resetCount)]
    }

    var body: some View {
        Group {
            if library.selected != nil || editor.isNew {
                editorContent
            } else {
                emptyState
            }
        }
        .onChange(of: library.selected?.id) { _, _ in
            if editor.showingHistory {
                editor.showingHistory = false
            }
        }
        .onChange(of: editor.titleFocusRequests) { _, _ in
            DispatchQueue.main.async { titleFocused = true }
        }
        .onChange(of: titleFocused) { _, focused in
            guard focused else { return }
            DispatchQueue.main.async {
                guard titleFocused else { return }
                (NSApp.keyWindow?.firstResponder as? NSTextView)?.selectAll(nil)
            }
        }
        .onAppear(perform: startTrackingOptionKey)
        .onDisappear(perform: stopTrackingOptionKey)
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
    }

    private func startTrackingOptionKey() {
        guard flagsMonitor == nil else { return }
        flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
            optionHeld = Self.isOptionHeldOutsideTextEditing(event)
            return event
        }
    }

    private func stopTrackingOptionKey() {
        if let flagsMonitor {
            NSEvent.removeMonitor(flagsMonitor)
            self.flagsMonitor = nil
        }
        optionHeld = false
    }

    private static func isOptionHeldOutsideTextEditing(_ event: NSEvent) -> Bool {
        event.modifierFlags.contains(.option) && !(NSApp.keyWindow?.firstResponder is NSTextView)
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
            statusBanner
            VStack(alignment: .leading, spacing: 12) {
                if let errorMessage = appState.errorMessage {
                    ErrorText(message: errorMessage)
                        .transition(.opacity)
                }
                EditorHeader(
                    appState: appState,
                    editor: editor,
                    library: library,
                    clipboard: clipboard,
                    titleFocus: $titleFocused,
                    firstValueFocus: $firstValueFocused
                )
                EditorMetadataSection(editor: editor, library: library)
                    .padding(.leading, 50)
                    .disabled(isTrashed)
            }
            .animation(Motion.snap, value: appState.errorMessage)
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 14)
            .background(
                DitheredGradient(tint: editor.draft.secretType.tint)
                    .animation(Motion.fade, value: editor.draft.secretType)
            )

            Divider()

            lowerPane
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)
                .id(sectionIdentity)
                .transaction(value: sectionIdentity) { $0.animation = nil }
                .disabled(isTrashed)
        }
        .animation(Motion.snap, value: [isTrashed, isArchived, library.selectedChangedExternally])
    }

    @ViewBuilder
    private var lowerPane: some View {
        if editor.draft.secretType.usesTextEditor {
            VStack(alignment: .leading, spacing: 16) {
                BodyEditorSection(
                    appState: appState,
                    editor: editor,
                    clipboard: clipboard,
                    optionHeld: optionHeld,
                    updatedAt: library.selected?.updatedAt
                )
                notesAndTimestamps
            }
            .padding(24)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    FieldsSection(
                        appState: appState,
                        editor: editor,
                        clipboard: clipboard,
                        optionHeld: optionHeld,
                        updatedAt: library.selected?.updatedAt,
                        firstValueFocus: $firstValueFocused
                    )
                    notesAndTimestamps
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder
    private var statusBanner: some View {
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
        .transition(.rise)
    }

    @ViewBuilder
    private var notesAndTimestamps: some View {
        DitheredRule(tint: editor.draft.secretType.tint)
        VStack(alignment: .leading, spacing: 8) {
            EditorSectionHeader(title: String(localized: "Notes"))
            PlaceholderTextEditor(
                text: $editor.draft.notes,
                placeholder: String(localized: "Add notes…"),
                font: .body,
                inset: 6,
                focus: $notesFocused
            )
            .frame(minHeight: 64, maxHeight: 120)
            .bezel(focused: notesFocused)
        }
        if let selected = library.selected {
            Text("Created \(DisplayDate.format(selected.createdAt))  ·  Updated \(DisplayDate.format(selected.updatedAt))")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
