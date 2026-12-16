import AppKit
import SwiftUI

enum SecuritySheet: Equatable {
    case recoveryKey(String)
    case recoveryUnlock
    case changePassword
    case resetPassword
}

struct SecuritySheetView: View {
    let sheet: SecuritySheet
    @ObservedObject var appState: AppState
    @ObservedObject var security: SecurityStore

    var body: some View {
        switch sheet {
        case .recoveryKey(let code):
            RecoveryKeySheet(code: code, appState: appState, security: security)
        case .recoveryUnlock:
            RecoveryUnlockSheet(appState: appState, security: security)
        case .changePassword:
            PasswordSheet(appState: appState, security: security, mode: .change)
        case .resetPassword:
            PasswordSheet(appState: appState, security: security, mode: .reset)
        }
    }
}

private struct RecoveryKeySheet: View {
    let code: String
    @ObservedObject var appState: AppState
    @ObservedObject var security: SecurityStore
    @State private var stored = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Your Recovery Key", systemImage: "key.horizontal.fill")
                .font(.headline)
            Text("This is the only way back in if you forget your master password. It is shown once, so store it somewhere safe, outside this Mac.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            RecoveryKeyCard(code: code, appState: appState)

            Toggle("I’ve stored this recovery key somewhere safe", isOn: $stored)

            HStack {
                Spacer()
                Button("Done", action: security.confirmRecoveryKeyStored)
                    .prominentButtonStyle()
                    .disabled(!stored)
            }
        }
        .padding(24)
        .frame(width: 480)
    }
}

struct RecoveryKeyCard: View {
    let code: String
    @ObservedObject var appState: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(code)
                .font(.system(.title3, design: .monospaced).weight(.medium))
                .padding(14)
                .frame(maxWidth: .infinity)
                .bezel()

            HStack(spacing: 10) {
                CopyTextButton(clipboard: appState.clipboard, mark: .recoveryKey) {
                    appState.copyText(code, mark: .recoveryKey)
                }
                Button("Save Emergency Kit…") {
                    EmergencyKit.save(code: code, vaultPath: appState.vaultPath)
                }
                Spacer()
            }
        }
    }
}

private struct RecoveryUnlockSheet: View {
    private static let placeholder = Array(repeating: "XXXX", count: VaultLimits.recoveryCodeLength / 4)
        .joined(separator: "-")

    @ObservedObject var appState: AppState
    @ObservedObject var security: SecurityStore
    @State private var code = ""

    private var enteredCharacters: Int {
        code.filter { !$0.isWhitespace && $0 != "-" }.count
    }

    private var canSubmit: Bool {
        enteredCharacters == VaultLimits.recoveryCodeLength && !appState.isBusy
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Unlock with Recovery Key", systemImage: "key.horizontal")
                .font(.headline)
            Text("Enter the recovery key you saved when you set up the vault. You’ll pick a new master password right after.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            TextField("Recovery Key", text: $code, prompt: Text(verbatim: Self.placeholder))
                .textFieldStyle(.roundedBorder)
                .font(.system(.body, design: .monospaced))
                .autocorrectionDisabled()
                .onSubmit(submit)

            HStack {
                Text("\(min(enteredCharacters, VaultLimits.recoveryCodeLength)) of \(VaultLimits.recoveryCodeLength) characters")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            }

            if let errorMessage = appState.errorMessage {
                ErrorText(message: errorMessage)
                    .transition(.opacity)
            }

            HStack {
                Spacer()
                Button("Cancel") {
                    security.activeSheet = nil
                }
                .keyboardShortcut(.cancelAction)
                SubmitButton(title: String(localized: "Unlock"), isBusy: appState.isBusy, action: submit)
                    .disabled(!canSubmit)
            }
        }
        .animation(Motion.snap, value: appState.errorMessage)
        .padding(24)
        .frame(width: 480)
    }

    private func submit() {
        guard canSubmit else { return }
        security.unlockWithRecovery(code)
    }
}

private struct PasswordSheet: View {
    enum Mode {
        case change
        case reset
    }

    @ObservedObject var appState: AppState
    @ObservedObject var security: SecurityStore
    let mode: Mode
    @State private var current = ""
    @State private var newPassword = ""
    @State private var confirm = ""

    private var entry: NewPassword {
        NewPassword(password: newPassword, confirmation: confirm)
    }

    private var canSubmit: Bool {
        if mode == .change && current.isEmpty { return false }
        return entry.isValid && !appState.isBusy
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(
                mode == .change
                    ? String(localized: "Change Master Password")
                    : String(localized: "Set a New Master Password"),
                systemImage: "lock.rotation"
            )
            .font(.headline)
            Text(
                mode == .change
                    ? String(localized: "Every secret is re-encrypted with a fresh key. Your old recovery key stops working and a new one is issued.")
                    : String(localized: "You unlocked with your recovery key, so a new master password is required. A new recovery key is issued too.")
            )
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 10) {
                if mode == .change {
                    SecureField("Current password", text: $current)
                        .textFieldStyle(.roundedBorder)
                }
                SecureField("New password", text: $newPassword)
                    .textFieldStyle(.roundedBorder)
                PasswordStrengthMeter(password: newPassword)
                    .frame(maxWidth: .infinity, alignment: .leading)
                SecureField("Confirm new password", text: $confirm)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(submit)
                PasswordMatchStatus(entry: entry)
            }

            if let errorMessage = appState.errorMessage {
                ErrorText(message: errorMessage)
                    .transition(.opacity)
            }

            HStack {
                Spacer()
                if mode == .change {
                    Button("Cancel") {
                        security.activeSheet = nil
                    }
                    .keyboardShortcut(.cancelAction)
                    .disabled(appState.isBusy)
                }
                SubmitButton(
                    title: mode == .change ? String(localized: "Change Password") : String(localized: "Set Password"),
                    isBusy: appState.isBusy,
                    action: submit
                )
                .disabled(!canSubmit)
            }
        }
        .animation(Motion.snap, value: appState.errorMessage)
        .padding(24)
        .frame(width: 480)
        .interactiveDismissDisabled(appState.isBusy)
    }

    private func submit() {
        guard canSubmit else { return }
        if mode == .change {
            security.changePassword(current: current, new: newPassword)
        } else {
            security.resetPassword(newPassword)
        }
    }
}
