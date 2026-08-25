import SwiftUI

struct AuthView: View {
    @ObservedObject var appState: AppState
    @State private var password = ""
    @State private var confirm = ""
    @FocusState private var passwordFocused: Bool
    @State private var submitted = false

    private var isSetup: Bool { appState.stage == .setup }

    private var canSubmit: Bool {
        if appState.isBusy || password.isEmpty { return false }
        if isSetup {
            return password.count >= AppState.minimumPasswordLength && password == confirm
        }
        return true
    }

    var body: some View {
        VStack(spacing: 22) {
            Spacer()

            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 84, height: 84)

            VStack(spacing: 6) {
                Text(isSetup ? "Create your vault" : "Unlock Lockbox")
                    .font(.title2.weight(.semibold))
                Text(
                    isSetup
                        ? "Pick a master password. It is never stored."
                        : "Enter your master password to continue."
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

            Spacer()
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear { passwordFocused = true }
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
            return isSetup ? "Creating…" : "Unlocking…"
        }
        return isSetup ? "Create Vault" : "Unlock"
    }

    private func submit() {
        guard canSubmit else { return }
        submitted = true
        if isSetup {
            appState.createVault(password: password, confirm: confirm)
        } else {
            appState.unlock(password: password)
        }
    }
}
