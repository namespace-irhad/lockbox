import SwiftUI

struct AuthView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var security: SecurityStore
    @State private var password = ""
    @FocusState private var passwordFocused: Bool
    @State private var submitted = false
    @State private var shakes = 0

    private let fieldWidth: CGFloat = 300

    private var canSubmit: Bool {
        !appState.isBusy && !password.isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer()

            VStack(spacing: 14) {
                SealMark(visible: !appState.isBusy, width: 104, revealDuration: 0.7)
                    .padding(.bottom, 6)

                passwordField
                if let notice = appState.lockNotice {
                    Text(notice)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

                if let errorMessage = appState.errorMessage {
                    ErrorText(message: errorMessage)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: fieldWidth + 40)
                        .transition(.opacity)
                }
            }
            .animation(Motion.snap, value: appState.errorMessage)

            Spacer()

            footer
                .padding(.bottom, 20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 32)
        .sealBackground()
        .onAppear {
            passwordFocused = true
            if security.canUnlockWithBiometrics, !security.hasAutoPrompted {
                security.hasAutoPrompted = true
                security.unlockWithBiometrics()
            }
        }
        .onChange(of: appState.isBusy) { _, busy in
            guard submitted, !busy else { return }
            submitted = false
            if appState.errorMessage == nil {
                password = ""
            } else {
                passwordFocused = true
                MasterPasswordField.shake($shakes)
            }
        }
    }

    private var passwordField: some View {
        MasterPasswordField(
            password: $password,
            isBusy: appState.isBusy,
            focused: $passwordFocused,
            shakes: shakes,
            canSubmit: canSubmit,
            onTouchID: security.canUnlockWithBiometrics ? { security.unlockWithBiometrics() } : nil,
            onSubmit: submit
        )
        .frame(width: fieldWidth)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button("Use Recovery Key…") {
                appState.errorMessage = nil
                security.activeSheet = .recoveryUnlock
            }
            Text(verbatim: "·")
                .foregroundStyle(.tertiary)
            RestoreFromBackupButton(appState: appState)
        }
        .buttonStyle(.plain)
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private func submit() {
        guard canSubmit else { return }
        submitted = true
        security.unlock(password: password)
    }
}

struct RestoreFromBackupButton: View {
    @ObservedObject var appState: AppState

    var body: some View {
        Button("Restore from Backup…") {
            NSApp.sendAction(
                #selector(MainWindowController.restoreVault(_:)),
                to: nil,
                from: nil
            )
        }
        .disabled(!appState.canRestore)
    }
}

extension View {
    func sealBackground() -> some View {
        background {
            Color(nsColor: .windowBackgroundColor)
            DitheredGlow(tint: Theme.seal, center: UnitPoint(x: 0.5, y: 0.42))
        }
    }
}
