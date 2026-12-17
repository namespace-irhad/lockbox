import SwiftUI

struct QuickUnlockView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var security: SecurityStore
    let requests: CLIPendingRequests?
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
            if let requests {
                PendingRequestText(requests: requests)
            }
            MasterPasswordField(
                password: $password,
                isBusy: appState.isBusy,
                focused: $focused,
                shakes: shakes,
                canSubmit: canSubmit,
                onTouchID: security.canUnlockWithBiometrics
                    ? {
                        requests?.noteAuthenticationStarted()
                        security.unlockWithBiometrics(for: requests?.first?.action) { _ in
                            requests?.noteAuthenticationFailed()
                        }
                    }
                    : nil,
                onSubmit: submit
            )
            if let errorMessage = appState.errorMessage {
                ErrorText(message: errorMessage)
                    .multilineTextAlignment(.center)
                    .transition(.opacity)
            }
            if let requests {
                KeepUnlockedToggle(requests: requests)
                Button("Cancel", action: onDismiss)
                    .controlSize(.small)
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
                requests?.noteAuthenticationFailed()
                MasterPasswordField.shake($shakes)
            }
        }
    }

    private func submit() {
        guard canSubmit else { return }
        requests?.noteAuthenticationStarted()
        security.unlock(password: password)
    }
}

private struct KeepUnlockedToggle: View {
    @ObservedObject var requests: CLIPendingRequests

    var body: some View {
        Toggle("Keep unlocked for 10 minutes", isOn: $requests.keepsUnlocked)
            .toggleStyle(.checkbox)
            .controlSize(.small)
            .help("Lockbox won’t lock when idle for the next 10 minutes. Locking it yourself, locking the screen or sleep still lock it.")
    }
}

private struct PendingRequestText: View {
    @ObservedObject var requests: CLIPendingRequests

    var body: some View {
        if let first = requests.first {
            VStack(spacing: 4) {
                Text(first.action)
                    .font(.callout)
                if let reason = first.reason {
                    Text(CLIRequestSummary.reasonLine(reason))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let grant = first.grant {
                    Text(grant)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                }
                if let others = requests.others {
                    Text(others)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .multilineTextAlignment(.center)
        }
    }
}
