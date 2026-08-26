import SwiftUI

struct SidebarView: View {
    @ObservedObject var library: SecretLibraryStore

    var body: some View {
        List(selection: $library.filter) {
            Section("Library") {
                Label("All Secrets", systemImage: "tray.full")
                    .badge(library.count(for: .all))
                    .tag(SidebarFilter.all)
            }
            Section("Types") {
                ForEach(SecretType.all, id: \.self) { type in
                    Label(type.label, systemImage: type.symbol)
                        .badge(library.count(for: .type(type)))
                        .tag(SidebarFilter.type(type))
                }
            }
            Section("Folders") {
                ForEach(library.folders, id: \.self) { folder in
                    Label(folder, systemImage: "folder")
                        .badge(library.count(for: .folder(folder)))
                        .tag(SidebarFilter.folder(folder))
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
                    if let name = MacAlerts.promptText(
                        title: String(localized: "New Folder"),
                        message: String(localized: "Name the folder."),
                        initial: ""
                    ) {
                        library.addFolder(name)
                        library.filter = .folder(name)
                    }
                } label: {
                    Label("Add Folder…", systemImage: "plus")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .listStyle(.sidebar)
    }
}
