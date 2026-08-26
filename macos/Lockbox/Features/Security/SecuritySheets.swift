import AppKit
import SwiftUI

enum SecuritySheet: Identifiable, Equatable {
    case recoveryKey(String)
    case recoveryUnlock
    case changePassword
    case resetPassword

    var id: String {
        switch self {
        case .recoveryKey: return "recoveryKey"
        case .recoveryUnlock: return "recoveryUnlock"
        case .changePassword: return "changePassword"
        case .resetPassword: return "resetPassword"
        }
    }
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
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Your Recovery Key", systemImage: "key.horizontal.fill")
                .font(.headline)
            Text("This is the only way back in if you forget your master password. It is shown once — store it somewhere safe, outside this Mac.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Text(code)
                .font(.system(.title3, design: .monospaced).weight(.medium))
                .textSelection(.enabled)
                .padding(14)
                .frame(maxWidth: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color(nsColor: .textBackgroundColor))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color(nsColor: .separatorColor).opacity(0.65), lineWidth: 1)
                )

            HStack(spacing: 10) {
                Button(copied ? String(localized: "Copied") : String(localized: "Copy")) {
                    appState.copyTransient(code)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + ClipboardService.flashSeconds) {
                        copied = false
                    }
                }
                Button("Save to File…") {
                    saveToFile()
                }
                Spacer()
            }

            Toggle("I've stored this recovery key somewhere safe", isOn: $stored)

            HStack {
                Spacer()
                Button("Done") {
                    security.activeSheet = nil
                }
                .buttonStyle(.borderedProminent)
                .disabled(!stored)
            }
        }
        .padding(24)
        .frame(width: 500)
    }

    private func saveToFile() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "lockbox-recovery-key.txt"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? Data((code + "\n").utf8).write(to: url, options: .atomic)
    }
}

private struct RecoveryUnlockSheet: View {
    @ObservedObject var appState: AppState
    @ObservedObject var security: SecurityStore
    @State private var code = ""

    private var cleanedCount: Int {
        code.filter { !$0.isWhitespace && $0 != "-" }.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Unlock with Recovery Key", systemImage: "key.horizontal")
                .font(.headline)
            Text("Enter the recovery key you saved when you set up the vault. You'll pick a new master password right after.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            TextField("XXXX-XXXX-XXXX-XXXX-XXXX-XXXX-XXXX-XXXX", text: $code)
                .textFieldStyle(.roundedBorder)
                .font(.system(.body, design: .monospaced))
                .autocorrectionDisabled()
                .onSubmit(submit)

            HStack {
                Text("\(min(cleanedCount, 32)) of 32 characters")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            }

            if let errorMessage = appState.errorMessage {
                Text(errorMessage)
                    .font(.callout)
                    .foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("Cancel") {
                    security.activeSheet = nil
                }
                .keyboardShortcut(.cancelAction)
                Button {
                    submit()
                } label: {
                    HStack(spacing: 6) {
                        if appState.isBusy {
                            ProgressView().controlSize(.small)
                        }
                        Text("Unlock")
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(cleanedCount != 32 || appState.isBusy)
            }
        }
        .padding(24)
        .frame(width: 460)
    }

    private func submit() {
        guard cleanedCount == 32, !appState.isBusy else { return }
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

    private var isValid: Bool {
        if mode == .change && current.isEmpty { return false }
        return newPassword.count >= AppState.minimumPasswordLength && newPassword == confirm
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
                if !confirm.isEmpty, confirm != newPassword {
                    Text("Passwords do not match.")
                        .font(.caption)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            if let errorMessage = appState.errorMessage {
                Text(errorMessage)
                    .font(.callout)
                    .foregroundStyle(.red)
            }

            HStack {
                Spacer()
                if mode == .change {
                    Button("Cancel") {
                        security.activeSheet = nil
                    }
                    .keyboardShortcut(.cancelAction)
                }
                Button {
                    submit()
                } label: {
                    HStack(spacing: 6) {
                        if appState.isBusy {
                            ProgressView().controlSize(.small)
                        }
                        Text(mode == .change ? String(localized: "Change Password") : String(localized: "Set Password"))
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!isValid || appState.isBusy)
            }
        }
        .padding(24)
        .frame(width: 440)
    }

    private func submit() {
        guard isValid, !appState.isBusy else { return }
        if mode == .change {
            security.changePassword(current: current, new: newPassword)
        } else {
            security.resetPassword(newPassword)
        }
    }
}
