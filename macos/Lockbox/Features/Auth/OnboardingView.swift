import SwiftUI

struct OnboardingView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var security: SecurityStore
    @State private var setupFlow = OnboardingFlow(offersTouchID: BiometricUnlock.isAvailable)
    @State private var password = ""
    @State private var confirm = ""
    @FocusState private var passwordFocused: Bool
    @FocusState private var confirmFocused: Bool
    @State private var submitted = false
    @State private var shakes = 0

    private let contentWidth: CGFloat = 400
    private let fieldWidth: CGFloat = 300

    private var flow: OnboardingFlow {
        security.onboarding ?? setupFlow
    }

    private var newPassword: NewPassword {
        NewPassword(password: password, confirmation: confirm)
    }

    private var canCreate: Bool {
        !appState.isBusy && newPassword.isValid
    }

    var body: some View {
        VStack(spacing: 0) {
            OnboardingProgress(count: flow.steps.count, position: flow.position)
                .padding(.top, 16)

            Spacer(minLength: 12)

            ZStack {
                stepContent
                    .id(flow.step)
                    .transition(.advance)
            }
            .frame(width: contentWidth)

            if let errorMessage = appState.errorMessage {
                ErrorText(message: errorMessage)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: contentWidth)
                    .padding(.top, 12)
                    .transition(.opacity)
            }

            Spacer(minLength: 12)

            controls
                .frame(width: contentWidth)
                .padding(.bottom, 20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 32)
        .sealBackground()
        .animation(Motion.snap, value: flow.step)
        .animation(Motion.snap, value: appState.errorMessage)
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

    @ViewBuilder
    private var stepContent: some View {
        switch flow.step {
        case .password:
            passwordStep
        case .recoveryKey:
            if let code = flow.recoveryKey {
                RecoveryKeyStep(code: code, appState: appState, security: security)
            }
        case .touchID:
            TouchIDStep(security: security)
        case .commandLine:
            CommandLineStep(access: appState.cliAccess)
        case .done:
            DoneStep()
        }
    }

    private var passwordStep: some View {
        VStack(spacing: 14) {
            OnboardingHeader(
                title: "Create your vault",
                message: "Pick a master password. Lockbox never stores it and cannot reset it."
            ) {
                SealMark(visible: !appState.isBusy, width: 80, revealDuration: 0.7)
            }

            MasterPasswordField(
                password: $password,
                isBusy: appState.isBusy,
                focused: $passwordFocused,
                shakes: shakes,
                showsSubmit: false,
                onSubmit: submitPassword
            )
            .frame(width: fieldWidth)

            SecureField("Confirm password", text: $confirm)
                .textFieldStyle(.plain)
                .focused($confirmFocused)
                .onSubmit(create)
                .disabled(appState.isBusy)
                .padding(.horizontal, 12)
                .frame(width: fieldWidth, height: 38)
                .bezel(focused: confirmFocused)

            PasswordStrengthMeter(password: password)
                .frame(width: fieldWidth)
            PasswordMatchStatus(entry: newPassword)
                .frame(width: fieldWidth)
        }
        .onAppear { passwordFocused = true }
    }

    private var controls: some View {
        HStack {
            if flow.step == .password {
                RestoreFromBackupButton(appState: appState)
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if flow.canGoBack {
                Button("Back", action: goBack)
                    .controlSize(.large)
            }
            Spacer()
            primaryButton
                .controlSize(.large)
        }
    }

    @ViewBuilder
    private var primaryButton: some View {
        switch flow.step {
        case .password:
            SubmitButton(
                title: appState.isBusy ? String(localized: "Creating…") : String(localized: "Create Vault"),
                isBusy: appState.isBusy,
                action: create
            )
            .disabled(!canCreate)
        case .done:
            SubmitButton(title: String(localized: "Get Started"), isBusy: false, action: proceed)
        case .recoveryKey, .touchID, .commandLine:
            SubmitButton(title: String(localized: "Continue"), isBusy: false, action: proceed)
                .disabled(!flow.canContinue)
        }
    }

    private func submitPassword() {
        if canCreate {
            create()
        } else {
            confirmFocused = true
        }
    }

    private func create() {
        guard canCreate else { return }
        submitted = true
        security.createVault(password: password, confirm: confirm)
    }

    private func proceed() {
        appState.errorMessage = nil
        security.continueOnboarding()
    }

    private func goBack() {
        appState.errorMessage = nil
        security.onboarding?.goBack()
    }
}
