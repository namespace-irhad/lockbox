import SwiftUI

private enum ActionRoom: Equatable {
    case full, withoutDiscard, compact

    init(headerWidth: CGFloat) {
        switch headerWidth {
        case 620...: self = .full
        case 540...: self = .withoutDiscard
        default: self = .compact
        }
    }
}

struct EditorHeader: View {
    private static let minimumTitleWidth: CGFloat = 110

    let appState: AppState
    @ObservedObject var editor: EditorStore
    @ObservedObject var library: SecretLibraryStore
    let clipboard: ClipboardService
    let titleFocus: FocusState<Bool>.Binding
    let firstValueFocus: FocusState<Bool>.Binding
    @State private var room = ActionRoom.full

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

            actions(showsCopyAll: room != .compact, showsDiscard: room == .full)
                .layoutPriority(1)
        }
        .onGeometryChange(for: ActionRoom.self) { ActionRoom(headerWidth: $0.size.width) } action: { room = $0 }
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
                    .animation(Motion.fade, value: canDiscard)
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
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.bounce, value: isFavorite)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(IconButtonStyle())
        .help(title)
        .accessibilityLabel(Text(title))
        .id(id)
    }

    private var saveButton: some View {
        Button("Save") { appState.saveCurrentDraft() }
            .prominentButtonStyle()
            .disabled(!editor.canSave)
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
