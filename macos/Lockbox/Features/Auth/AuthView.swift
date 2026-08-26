import SwiftUI

struct AuthView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var security: SecurityStore
    @State private var password = ""
    @State private var confirm = ""
    @FocusState private var passwordFocused: Bool
    @State private var submitted = false

    private var isSetup: Bool { security.stage == .setup }

    private var canSubmit: Bool {
        if appState.isBusy || password.isEmpty { return false }
        if isSetup {
            return password.count >= AppState.minimumPasswordLength && password == confirm
        }
        return true
    }

    private var biometricsReady: Bool {
        !isSetup && security.hasDeviceKey && BiometricUnlock.isEnrolled
    }

    var body: some View {
        VStack(spacing: 22) {
            Spacer()

            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 84, height: 84)

            VStack(spacing: 6) {
                Text(isSetup ? String(localized: "Create your vault") : String(localized: "Unlock Lockbox"))
                    .font(.title2.weight(.semibold))
                Text(
                    isSetup
                        ? String(localized: "Pick a master password. It is never stored.")
                        : String(localized: "Enter your master password to continue.")
                )
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
            }

            VStack(spacing: 10) {
                SecureField("Master password", text: $password)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 280)
                    .focused($passwordFocused)
                    .onSubmit(submit)
                    .disabled(appState.isBusy)

                if isSetup {
                    PasswordStrengthMeter(password: password)
                    SecureField("Confirm password", text: $confirm)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 280)
                        .onSubmit(submit)
                        .disabled(appState.isBusy)
                    if !confirm.isEmpty, confirm != password {
                        Text("Passwords do not match.")
                            .font(.caption)
                            .foregroundStyle(.red)
                            .frame(width: 280, alignment: .leading)
                    }
                }
            }

            if let errorMessage = appState.errorMessage {
                Text(errorMessage)
                    .foregroundStyle(.red)
                    .font(.callout)
            }

            Button {
                submit()
            } label: {
                HStack(spacing: 8) {
                    if appState.isBusy {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(buttonTitle)
                }
                .frame(minWidth: 110)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .disabled(!canSubmit)

            if biometricsReady {
                Button {
                    security.unlockWithBiometrics()
                } label: {
                    Label("Unlock with Touch ID", systemImage: "touchid")
                }
                .buttonStyle(.bordered)
                .disabled(appState.isBusy)
            }

            if !isSetup {
                Button("Forgot password? Use recovery key") {
                    appState.errorMessage = nil
                    security.activeSheet = .recoveryUnlock
                }
                .buttonStyle(.borderless)
                .font(.callout)
                .foregroundStyle(.secondary)
            }

            Spacer()
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
        .background(Color(nsColor: .windowBackgroundColor))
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
            }
        }
    }

    private var buttonTitle: String {
        if appState.isBusy {
            return isSetup ? String(localized: "Creating…") : String(localized: "Unlocking…")
        }
        return isSetup ? String(localized: "Create Vault") : String(localized: "Unlock")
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
