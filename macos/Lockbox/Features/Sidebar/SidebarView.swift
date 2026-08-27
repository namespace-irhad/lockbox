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
                    .tag(SidebarFilter.all)
                Label("Favorites", systemImage: "star")
                    .badge(library.count(for: .favorites))
                    .tag(SidebarFilter.favorites)
            }
            Section("Types") {
                ForEach(SecretType.all, id: \.self) { type in
                    if library.count(for: .type(type)) > 0 {
                        Label {
                            Text(type.label)
                        } icon: {
                            Image(systemName: type.symbol)
                                .foregroundStyle(type.tint)
                        }
                        .badge(library.count(for: .type(type)))
                        .tag(SidebarFilter.type(type))
                    }
                }
            }
            Section("Folders") {
                ForEach(library.folders, id: \.self) { folder in
                    Label(folder, systemImage: dropTarget == folder ? "folder.fill" : "folder")
                        .badge(library.count(for: .folder(folder)))
                        .tag(SidebarFilter.folder(folder))
                        .dropDestination(for: String.self) { ids, _ in
                            let known = ids.filter { id in
                                library.secrets.contains { $0.id == id }
                            }
                            guard !known.isEmpty else { return false }
                            for id in known {
                                library.moveToFolder(id: id, folder: folder)
                            }
                            return true
                        } isTargeted: { over in
                            if over {
                                dropTarget = folder
                            } else if dropTarget == folder {
                                dropTarget = nil
                            }
                        }
                        .contextMenu {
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
                Button {
                    promptNewFolder()
                } label: {
                    Label("Add Folder…", systemImage: "plus")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            Section {
                if library.count(for: .archive) > 0 {
                    Label("Archive", systemImage: "archivebox")
                        .badge(library.count(for: .archive))
                        .tag(SidebarFilter.archive)
                }
                Label("Trash", systemImage: "trash")
                    .badge(library.count(for: .trash))
                    .tag(SidebarFilter.trash)
                    .contextMenu {
                        Button("Empty Trash…", role: .destructive) {
                            appState.emptyTrash()
                        }
                        .disabled(library.trashed.isEmpty)
                    }
            }
        }
        .listStyle(.sidebar)
        .contextMenu {
            Button("New Folder…") {
                promptNewFolder()
            }
        }
    }

    private func promptNewFolder() {
        if let name = MacAlerts.promptText(
            title: String(localized: "New Folder"),
            message: String(localized: "Name the folder."),
            initial: ""
        ) {
            library.addFolder(name)
            library.filter = .folder(name)
        }
    }
}
