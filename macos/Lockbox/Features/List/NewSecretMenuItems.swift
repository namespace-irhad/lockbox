import SwiftUI

struct NewSecretMenuItems: View {
    let appState: AppState

    var body: some View {
        Button("New Secret") {
            appState.newSecret()
        }
        Menu("New from Template") {
            ForEach(SecretType.allCases, id: \.self) { type in
                Button {
                    appState.newSecret(type: type)
                } label: {
                    SecretTypeMenuLabel(type: type)
                }
            }
        }
    }
}
