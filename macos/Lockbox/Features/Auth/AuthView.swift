import SwiftUI

struct AuthView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var security: SecurityStore
    @State private var password = ""
    @State private var confirm = ""
    @FocusState private var passwordFocused: Bool
    @State private var submitted = false

    private let fieldWidth: CGFloat = 300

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
        VStack(spacing: 0) {
            Spacer()

            VStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 64, height: 64)

                Text(isSetup ? String(localized: "Create your vault") : String(localized: "Unlock Lockbox"))
                    .font(.title3.weight(.semibold))

                if isSetup {
                    Text("Pick a master password. It is never stored.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: fieldWidth)
                        .padding(.bottom, 2)
                }

                passwordField

                if isSetup {
                    confirmField
                    PasswordStrengthMeter(password: password)
                        .frame(width: fieldWidth)
                    if !confirm.isEmpty, confirm != password {
                        Text("Passwords do not match.")
                            .font(.caption)
                            .foregroundStyle(.red)
                            .frame(width: fieldWidth, alignment: .leading)
                    }
                    Button {
                        submit()
                    } label: {
                        HStack(spacing: 8) {
                            if appState.isBusy {
                                ProgressView()
                                    .controlSize(.small)
                            }
                            Text(appState.isBusy ? String(localized: "Creating…") : String(localized: "Create Vault"))
                        }
                        .frame(minWidth: 110)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSubmit)
                    .padding(.top, 6)
                }

                if let errorMessage = appState.errorMessage {
                    Text(errorMessage)
                        .font(.callout)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: fieldWidth + 40)
                }
            }

            Spacer()

            footer
                .padding(.bottom, 20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 32)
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

    private var passwordField: some View {
        HStack(spacing: 2) {
            SecureField("Master password", text: $password)
                .textFieldStyle(.plain)
                .focused($passwordFocused)
                .onSubmit(submit)
                .disabled(appState.isBusy)
                .padding(.leading, 12)

            if appState.isBusy {
                ProgressView()
                    .controlSize(.small)
                    .padding(.trailing, 10)
            } else {
                if biometricsReady {
                    Button {
                        security.unlockWithBiometrics()
                    } label: {
                        Image(systemName: "touchid")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(.pink)
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Unlock with Touch ID")
                }
                if !isSetup {
                    Button(action: submit) {
                        Image(systemName: "arrow.right.circle.fill")
                            .font(.system(size: 21))
                            .foregroundStyle(
                                canSubmit
                                    ? Color.accentColor
                                    : Color(nsColor: .tertiaryLabelColor)
                            )
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSubmit)
                    .padding(.trailing, 4)
                }
            }
        }
        .frame(width: fieldWidth, height: 38)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color(nsColor: .textBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(
                    passwordFocused
                        ? Color.accentColor.opacity(0.7)
                        : Color(nsColor: .separatorColor).opacity(0.65),
                    lineWidth: passwordFocused ? 1.5 : 1
                )
        )
    }

    private var confirmField: some View {
        SecureField("Confirm password", text: $confirm)
            .textFieldStyle(.plain)
            .onSubmit(submit)
            .disabled(appState.isBusy)
            .padding(.horizontal, 12)
            .frame(width: fieldWidth, height: 38)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color(nsColor: .textBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.65), lineWidth: 1)
            )
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if !isSetup {
                Button("Forgot password? Use recovery key") {
                    appState.errorMessage = nil
                    security.activeSheet = .recoveryUnlock
                }
                Text("·")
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
