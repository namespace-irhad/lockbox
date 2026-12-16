import SwiftUI

struct OnboardingProgress: View {
    let count: Int
    let position: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { index in
                Capsule()
                    .fill(index <= position ? Theme.seal : Color(nsColor: .separatorColor))
                    .opacity(index < position ? 0.45 : 1)
                    .frame(width: index == position ? 22 : 7, height: 7)
            }
        }
        .animation(Motion.snap, value: position)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(position + 1) of \(count)")
    }
}

struct OnboardingHeader<Mark: View>: View {
    let title: LocalizedStringKey
    let message: LocalizedStringKey
    @ViewBuilder let mark: Mark

    var body: some View {
        VStack(spacing: 8) {
            mark
                .padding(.bottom, 4)
            Text(title)
                .font(.title3.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

extension OnboardingHeader where Mark == OnboardingSymbol {
    init(symbol: String, title: LocalizedStringKey, message: LocalizedStringKey) {
        self.init(title: title, message: message) { OnboardingSymbol(name: symbol) }
    }
}

struct OnboardingSymbol: View {
    let name: String

    var body: some View {
        Image(systemName: name)
            .font(.system(size: 24))
            .foregroundStyle(Theme.seal)
            .frame(width: 52, height: 52)
            .background(Circle().fill(Theme.seal.opacity(0.12)))
            .accessibilityHidden(true)
    }
}

private struct SettingRow<Control: View>: View {
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    @ViewBuilder let control: Control
    @SwiftUI.Environment(\.isEnabled) private var isEnabled

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .opacity(isEnabled ? 1 : 0.45)
            .frame(maxWidth: .infinity, alignment: .leading)
            control
        }
        .padding(.vertical, 2)
        .animation(Motion.fade, value: isEnabled)
    }
}

private struct SwitchRow: View {
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    @Binding var isOn: Bool

    var body: some View {
        SettingRow(title: title, detail: detail) {
            Toggle(title, isOn: $isOn)
                .toggleStyle(.switch)
                .labelsHidden()
        }
    }
}

private extension View {
    func onboardingCard() -> some View {
        padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .bezel(cornerRadius: 10)
    }
}

struct RecoveryKeyStep: View {
    let code: String
    @ObservedObject var appState: AppState
    @ObservedObject var security: SecurityStore

    private var stored: Binding<Bool> {
        Binding(
            get: { security.onboarding?.recoveryKeyStored ?? false },
            set: { security.onboarding?.recoveryKeyStored = $0 }
        )
    }

    var body: some View {
        VStack(spacing: 18) {
            OnboardingHeader(
                symbol: "key.horizontal.fill",
                title: "Your Recovery Key",
                message: "This is the only way back in if you forget your master password. It is shown once, so store it somewhere safe, outside this Mac."
            )
            RecoveryKeyCard(code: code, appState: appState)
            Toggle("I’ve stored this recovery key somewhere safe", isOn: stored)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct TouchIDStep: View {
    @ObservedObject var security: SecurityStore

    var body: some View {
        VStack(spacing: 18) {
            OnboardingHeader(
                symbol: "touchid",
                title: "Use Touch ID",
                message: "Unlock Lockbox with your fingerprint instead of typing your master password every time."
            )
            SwitchRow(
                title: "Unlock with Touch ID",
                detail: "Your master password still works.",
                isOn: Binding(get: { security.canUnlockWithBiometrics }, set: security.setBiometricsEnabled)
            )
            .onboardingCard()
        }
    }
}

struct CommandLineStep: View {
    @ObservedObject var access: CLIAccess
    private let tool = CommandLineTool.bundled
    @State private var isInstalled = CommandLineTool.bundled.isInstalled
    @State private var failure: String?
    @State private var copied = false

    private var agentPrompt: String {
        String(localized: "Use the lockbox CLI for secrets. Run `lockbox list` to see what exists and `lockbox run -- <command>` to start a program with them as environment variables. Pass --reason explaining why you need a secret. Never print secret values.")
    }

    var body: some View {
        VStack(spacing: 16) {
            OnboardingHeader(
                symbol: "terminal",
                title: "Command Line & Agents",
                message: "Let scripts and AI agents use your secrets through the lockbox command."
            )
            VStack(spacing: 10) {
                SwitchRow(
                    title: "Command-line access",
                    detail: "Read secrets while unlocked. Each new program asks once.",
                    isOn: Binding(
                        get: { access.isEnabled },
                        set: { enabled in withAnimation(Motion.snap) { access.setEnabled(enabled) } }
                    )
                )
                Divider()
                SwitchRow(
                    title: "Allow changes",
                    detail: "Create, update and trash secrets.",
                    isOn: Binding(get: { access.allowsChanges }, set: access.setAllowsChanges)
                )
                .disabled(!access.isEnabled)
                Divider()
                SettingRow(title: "Terminal command", detail: installDetail) {
                    installControl
                }
            }
            .onboardingCard()
            agentPromptCard
        }
        .animation(Motion.snap, value: isInstalled)
    }

    private var installDetail: LocalizedStringKey {
        if let failure {
            return LocalizedStringKey(failure)
        }
        return tool.isBundled ? "Adds lockbox to your PATH." : "Not included in this build."
    }

    @ViewBuilder
    private var installControl: some View {
        if isInstalled {
            Label("Installed", systemImage: "checkmark.circle.fill")
                .foregroundStyle(Theme.success)
                .font(.callout)
        } else {
            Button("Install", action: install)
                .disabled(!tool.isBundled)
        }
    }

    private var agentPromptCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Tell your agent")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(copied ? "Copied" : "Copy", action: copyPrompt)
                    .controlSize(.small)
                    .contentTransition(.opacity)
                    .animation(Motion.fade, value: copied)
            }
            Text(agentPrompt)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onboardingCard()
    }

    private func install() {
        failure = tool.installReportingFailure()
        isInstalled = tool.isInstalled
    }

    private func copyPrompt() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(agentPrompt, forType: .string)
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copied = false }
    }
}

struct DoneStep: View {
    var body: some View {
        OnboardingHeader(
            title: "You’re all set",
            message: "You can change any of this later in Settings."
        ) {
            SealMark(width: 80, revealDuration: 0.7)
        }
    }
}
