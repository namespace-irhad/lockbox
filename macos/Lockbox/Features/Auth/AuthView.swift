import SwiftUI

struct AuthView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var security: SecurityStore
    @State private var password = ""
    @State private var confirm = ""
    @FocusState private var passwordFocused: Bool
    @FocusState private var confirmFocused: Bool
    @State private var submitted = false
    @State private var shakes = 0

    private let fieldWidth: CGFloat = 300

    private var isSetup: Bool { security.stage == .setup }

    private var newPassword: NewPassword {
        NewPassword(password: password, confirmation: confirm)
    }

    private var canSubmit: Bool {
        if appState.isBusy || password.isEmpty { return false }
        return !isSetup || newPassword.isValid
    }

    private var biometricsReady: Bool {
        !isSetup && security.canUnlockWithBiometrics
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer()

            VStack(spacing: 14) {
                SealMark(visible: !appState.isBusy, width: 104, revealDuration: 0.7)
                    .padding(.bottom, 6)

                if isSetup {
                    Text("Create your vault")
                        .font(.title3.weight(.semibold))
                    Text("Pick a master password. Lockbox never stores it and cannot reset it.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: fieldWidth)
                        .padding(.bottom, 2)
                }

                passwordField
                if let notice = appState.lockNotice {
                    Text(notice)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

                if isSetup {
                    confirmField
                    PasswordStrengthMeter(password: password)
                        .frame(width: fieldWidth)
                    PasswordMismatchText()
                        .frame(width: fieldWidth, alignment: .leading)
                        .opacity(newPassword.isMismatched ? 1 : 0)
                        .animation(Motion.fade, value: newPassword.isMismatched)
                    createButton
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
        .background {
            Color(nsColor: .windowBackgroundColor)
            DitheredGlow(tint: Theme.seal, center: UnitPoint(x: 0.5, y: 0.42))
        }
        .onAppear {
            passwordFocused = true
            if biometricsReady, !security.hasAutoPrompted {
                security.hasAutoPrompted = true
                security.unlockWithBiometrics()
            }
        }
        .onChange(of: appState.isBusy) { _, busy in
            guard submitted, !busy else { return }
            submitted = false
            if appState.errorMessage == nil {
                password = ""
                confirm = ""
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
            showsSubmit: !isSetup,
            onTouchID: biometricsReady ? { security.unlockWithBiometrics() } : nil,
            onSubmit: submit
        )
        .frame(width: fieldWidth)
    }

    private var confirmField: some View {
        SecureField("Confirm password", text: $confirm)
            .textFieldStyle(.plain)
            .focused($confirmFocused)
            .onSubmit(submit)
            .disabled(appState.isBusy)
            .padding(.horizontal, 12)
            .frame(width: fieldWidth, height: 38)
            .bezel(focused: confirmFocused)
    }

    private var createButton: some View {
        SubmitButton(
            title: appState.isBusy ? String(localized: "Creating…") : String(localized: "Create Vault"),
            isBusy: appState.isBusy,
            action: submit
        )
        .controlSize(.large)
        .disabled(!canSubmit)
        .padding(.top, 6)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if !isSetup {
                Button("Use Recovery Key…") {
                    appState.errorMessage = nil
                    security.activeSheet = .recoveryUnlock
                }
                Text(verbatim: "·")
                    .foregroundStyle(.tertiary)
            }
            Button("Restore from Backup…") {
                NSApp.sendAction(
                    #selector(MainWindowController.restoreVault(_:)),
                    to: nil,
                    from: nil
                )
            }
            .disabled(appState.isBusy)
        }
        .buttonStyle(.plain)
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private func submit() {
        guard canSubmit else { return }
        submitted = true
        if isSetup {
            security.createVault(password: password, confirm: confirm)
        } else {
            security.unlock(password: password)
        }
    }
}
