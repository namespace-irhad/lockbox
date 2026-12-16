import SwiftUI

struct SidebarView: View {
    let appState: AppState
    @ObservedObject var library: SecretLibraryStore
    @State private var dropTarget: String?

    var body: some View {
        List(selection: $library.filter) {
            Section("Library") {
                Label("All Secrets", systemImage: "tray.full")
                    .badge(library.count(for: .all))
                    .sidebarRow(.all, current: library.filter)
                Label("Favorites", systemImage: "star")
                    .badge(library.count(for: .favorites))
                    .sidebarRow(.favorites, current: library.filter)
                if library.count(for: .expiring) > 0 {
                    Label {
                        Text("Expiring Soon")
                    } icon: {
                        Image(systemName: "clock.badge.exclamationmark")
                            .foregroundStyle(Theme.staging)
                    }
                    .badge(library.count(for: .expiring))
                    .sidebarRow(.expiring, current: library.filter)
                }
            }
            Section("Types") {
                ForEach(SecretType.allCases, id: \.self) { type in
                    if library.count(for: .type(type)) > 0 {
                        Label {
                            Text(type.label)
                        } icon: {
                            Image(systemName: type.symbol)
                                .foregroundStyle(type.tint)
                        }
                        .badge(library.count(for: .type(type)))
                        .sidebarRow(.type(type), current: library.filter)
                    }
                }
            }
            Section("Folders") {
                ForEach(library.folders, id: \.self, content: folderRow)
                Button {
                    library.promptNewFolder()
                } label: {
                    Label("New Folder…", systemImage: "plus")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            Section {
                if library.count(for: .archive) > 0 {
                    Label("Archive", systemImage: "archivebox")
                        .badge(library.count(for: .archive))
                        .sidebarRow(.archive, current: library.filter)
                }
                Label("Trash", systemImage: "trash")
                    .badge(library.count(for: .trash))
                    .sidebarRow(.trash, current: library.filter)
                    .contextMenu {
                        Button("Empty Trash…", role: .destructive) {
                            appState.emptyTrash()
                        }
                        .disabled(library.visibleTrashIds.isEmpty)
                    }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .top, spacing: 0) {
            SpacePicker(library: library)
                .padding(.horizontal, 10)
                .padding(.top, 12)
                .padding(.bottom, 6)
        }
        .animation(Motion.snap, value: library.space)
        .animation(Motion.snap, value: library.folders)
        .contextMenu {
            Button("New Folder…") {
                library.promptNewFolder()
            }
            if library.hasManualFolderOrder {
                Button("Sort Folders A–Z", action: library.resetFolderOrder)
            }
        }
    }

    private func folderRow(_ folder: String) -> some View {
        Label(folder, systemImage: dropTarget == folder ? "folder.fill" : "folder")
            .contentTransition(.symbolEffect(.replace))
            .animation(Motion.fade, value: dropTarget == folder)
            .badge(library.count(for: .folder(folder)))
            .dragPayload(DragPayload.folder(folder))
            .dropTarget { payload in
                if library.isSecret(payload) { return .into }
                return DragPayload.folderName(payload) == nil ? nil : .reorder
            } intoTargeted: { targeted in
                if targeted {
                    dropTarget = folder
                } else if dropTarget == folder {
                    dropTarget = nil
                }
            } perform: { payload, placement in
                if let dragged = DragPayload.folderName(payload) {
                    library.moveFolder(dragged, beside: folder, after: placement == .after)
                } else {
                    library.moveToFolder(id: payload, folder: folder)
                }
            }
            .sidebarRow(.folder(folder), current: library.filter)
            .contextMenu {
                NewSecretMenuItems(appState: appState, folder: folder)
                Divider()
                if library.hasManualFolderOrder {
                    Button("Sort Folders A–Z", action: library.resetFolderOrder)
                    Divider()
                }
                Button("Rename…") {
                    if let name = MacAlerts.promptText(
                        title: String(localized: "Rename “\(folder)”"),
                        message: String(localized: "Secrets in this folder will move to the new name."),
                        initial: folder
                    ) {
                        library.renameFolder(folder, to: name)
                    }
                }
                if library.count(for: .folder(folder)) == 0 {
                    Button("Remove Folder", role: .destructive) {
                        library.removeEmptyFolder(folder)
                    }
                }
            }
    }
}

private extension View {
    func sidebarRow(_ filter: SidebarFilter, current: SidebarFilter) -> some View {
        rowHover(selected: filter == current).tag(filter)
    }
}
