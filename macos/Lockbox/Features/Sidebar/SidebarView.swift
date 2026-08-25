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
        }
        .listStyle(.sidebar)
    }
}
