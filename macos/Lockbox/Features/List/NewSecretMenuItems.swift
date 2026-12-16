import SwiftUI

struct NewSecretMenuItems: View {
    let appState: AppState
    var folder: String?

    var body: some View {
        Button("New Secret") {
            appState.newSecret(folder: folder)
        }
        Menu("New from Template") {
            ForEach(SecretType.allCases, id: \.self) { type in
                Button {
                    appState.newSecret(type: type, folder: folder)
                } label: {
                    SecretTypeMenuLabel(type: type)
                }
            }
        }
    }
}
