import SwiftUI

struct QuickUnlockView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var security: SecurityStore
    let requester: String?
    let onPasswordChange: (String) -> Void
    let onDismiss: () -> Void
    @State private var password = ""
    @State private var shakes = 0
    @FocusState private var focused: Bool

    private var canSubmit: Bool {
        !appState.isBusy && !password.isEmpty
    }

    var body: some View {
        VStack(spacing: 12) {
            Label("Unlock Vault", systemImage: "lock.fill")
                .font(.headline)
            if let requester {
                Text("The command-line tool “\(requester)” is asking for a secret.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            MasterPasswordField(
                password: $password,
                isBusy: appState.isBusy,
                focused: $focused,
                shakes: shakes,
                canSubmit: canSubmit,
                onTouchID: security.canUnlockWithBiometrics ? { security.unlockWithBiometrics(for: requester) } : nil,
                onSubmit: submit
            )
            if let errorMessage = appState.errorMessage {
                ErrorText(message: errorMessage)
                    .multilineTextAlignment(.center)
                    .transition(.opacity)
            }
        }
        .animation(Motion.snap, value: appState.errorMessage)
        .padding(20)
        .frame(width: 360)
        .paletteChrome()
        .onExitCommand(perform: onDismiss)
        .onAppear { focused = true }
        .onChange(of: password) { _, password in
            onPasswordChange(password)
        }
        .onChange(of: appState.isBusy) { _, busy in
            guard !busy else { return }
            password = ""
            focused = true
            if appState.errorMessage != nil {
                MasterPasswordField.shake($shakes)
            }
        }
    }

    private func submit() {
        guard canSubmit else { return }
        security.unlock(password: password)
    }
}
