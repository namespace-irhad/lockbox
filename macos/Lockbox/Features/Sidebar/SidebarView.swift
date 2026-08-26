import SwiftUI

struct SidebarView: View {
    @ObservedObject var appState: AppState

    var body: some View {
        List(selection: $appState.filter) {
            Section("Library") {
                Label("All Secrets", systemImage: "tray.full")
                    .badge(appState.count(for: .all))
                    .tag(AppState.SidebarFilter.all)
            }
            Section("Types") {
                ForEach(SecretType.all, id: \.self) { type in
                    Label(type.label, systemImage: type.symbol)
                        .badge(appState.count(for: .type(type)))
                        .tag(AppState.SidebarFilter.type(type))
                }
            }
            if !appState.folders.isEmpty {
                Section("Folders") {
                    ForEach(appState.folders, id: \.self) { folder in
                        Label(folder, systemImage: "folder")
                            .badge(appState.count(for: .folder(folder)))
                            .tag(AppState.SidebarFilter.folder(folder))
                            .contextMenu {
                                Button("Rename…") {
                                    if let name = MacAlerts.promptText(
                                        title: "Rename “\(folder)”",
                                        message: "Secrets in this folder will move to the new name.",
                                        initial: folder
                                    ) {
                                        appState.renameFolder(folder, to: name)
                                    }
                                }
                            }
                    }
                }
            }
        }
        .listStyle(.sidebar)
    }
}
