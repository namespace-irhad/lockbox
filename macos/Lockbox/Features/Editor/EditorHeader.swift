import SwiftUI

struct EditorHeader: View {
    private static let minimumTitleWidth: CGFloat = 220

    let appState: AppState
    @ObservedObject var editor: EditorStore
    @ObservedObject var library: SecretLibraryStore
    let clipboard: ClipboardService
    let titleFocus: FocusState<Bool>.Binding
    let firstValueFocus: FocusState<Bool>.Binding

    private var isTrashed: Bool {
        library.selected?.isTrashed == true
    }

    private var isArchived: Bool {
        library.selected?.isArchived == true
    }

    private var firstValueAcceptsFocus: Bool {
        guard !editor.draft.secretType.usesTextEditor, let first = editor.draft.fields.first else { return false }
        return !first.hidden || first.value.isEmpty
    }

    var body: some View {
        HStack(spacing: 12) {
            SecretTypeTile(type: editor.draft.secretType, side: 38)
            TextField("Name", text: Binding(get: { editor.draft.title }, set: editor.setTitle))
                .textFieldStyle(.plain)
                .font(.title2.weight(.semibold))
                .truncationMode(.tail)
                .focused(titleFocus)
                .disabled(isTrashed)
                .onKeyPress(.tab) {
                    guard firstValueAcceptsFocus else { return .ignored }
                    firstValueFocus.wrappedValue = true
                    return .handled
                }
                .frame(minWidth: Self.minimumTitleWidth)

            ViewThatFits(in: .horizontal) {
                actions(showsCopyAll: true, showsDiscard: true)
                actions(showsCopyAll: true, showsDiscard: false)
                actions(showsCopyAll: false, showsDiscard: false)
            }
            .layoutPriority(1)
        }
    }

    private func actions(showsCopyAll: Bool, showsDiscard: Bool) -> some View {
        HStack(spacing: 12) {
            if let selected = library.selected, !isTrashed, !isArchived {
                favoriteButton(id: selected.id)
            }
            if showsCopyAll {
                CopyTextButton(
                    clipboard: clipboard,
                    mark: .all,
                    title: String(localized: "Copy All"),
                    minWidth: 70
                ) {
                    appState.copyAll()
                }
                .buttonStyle(.bordered)
                .disabled(!editor.canCopyAll)
                .help("Copy the whole secret")
            }
            if showsDiscard {
                Button("Discard", action: appState.confirmDiscardChanges)
                    .buttonStyle(.bordered)
                    .disabled(!canDiscard)
            }
            saveButton
            if library.selected != nil || !showsDiscard {
                MoreMenu(systemName: "ellipsis.circle", iconSize: 16, side: 28) {
                    collapsedActions(showsCopyAll: showsCopyAll, showsDiscard: showsDiscard)
                    if let selected = library.selected {
                        if !showsDiscard {
                            Divider()
                        }
                        moreMenuItems(selected)
                    }
                }
            }
        }
        .fixedSize()
    }

    private var canDiscard: Bool {
        !isTrashed && (editor.isNew || editor.isDirty)
    }

    @ViewBuilder
    private func collapsedActions(showsCopyAll: Bool, showsDiscard: Bool) -> some View {
        if !showsCopyAll {
            Button(action: { appState.copyAll() }) {
                Label("Copy All", systemImage: "doc.on.doc")
            }
            .disabled(!editor.canCopyAll)
        }
        if !showsDiscard {
            Button(action: appState.confirmDiscardChanges) {
                Label("Discard", systemImage: "arrow.uturn.backward")
            }
            .disabled(!canDiscard)
        }
    }

    private func favoriteButton(id: String) -> some View {
        let isFavorite = library.isFavorite(id)
        let title = library.favoriteActionTitle(id)
        return Button {
            library.toggleFavorite(id)
        } label: {
            Image(systemName: isFavorite ? "star.fill" : "star")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(isFavorite ? Color(nsColor: .systemYellow) : Color.secondary)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(Text(title))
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

    @ViewBuilder
    private func moreMenuItems(_ selected: Secret) -> some View {
        if isTrashed {
            Button("Restore") {
                appState.restoreFromTrash()
            }
            Divider()
            Button("Delete Forever…", role: .destructive) {
                appState.deleteSelected()
            }
        } else {
            if isArchived {
                Button {
                    appState.unarchiveSecret()
                } label: {
                    Label("Unarchive", systemImage: "archivebox")
                }
            } else {
                Button {
                    library.toggleFavorite(selected.id)
                } label: {
                    Label(
                        library.favoriteActionTitle(selected.id),
                        systemImage: library.isFavorite(selected.id) ? "star.slash" : "star"
                    )
                }
            }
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
            if !isArchived {
                Button {
                    appState.archiveSecret()
                } label: {
                    Label("Move to Archive", systemImage: "archivebox")
                }
            }
            Button(role: .destructive, action: appState.deleteSelected) {
                Label("Move to Trash", systemImage: "trash")
            }
        }
    }
}
