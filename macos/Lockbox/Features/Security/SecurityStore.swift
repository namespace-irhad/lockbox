import AppKit
import Combine
import LocalAuthentication
import SwiftUI

enum VaultStage {
    case setup
    case locked
    case unlocked
}

@MainActor
final class SecurityStore: ObservableObject {
    @Published var stage: VaultStage = .setup {
        didSet {
            if stage != .unlocked {
                onboarding = nil
            }
            stageChanged.send(stage)
        }
    }
    @Published var activeSheet: SecuritySheet? {
        didSet { enforcePasswordReset() }
    }
    @Published var onboarding: OnboardingFlow?
    @Published private(set) var hasRecovery = false
    @Published private(set) var hasDeviceKey = false

    let stageChanged = PassthroughSubject<VaultStage, Never>()
    var hasAutoPrompted = false
    var needsPasswordReset = false
    var pendingLock: AutoLockController.LockReason?

    private unowned let appState: AppState
    private var biometricPrompt: LAContext?

    init(appState: AppState) {
        self.appState = appState
    }

    var canUnlockWithBiometrics: Bool {
        hasDeviceKey && BiometricUnlock.isEnrolled
    }

    var showsLibrary: Bool {
        stage == .unlocked && onboarding == nil
    }

    func refreshStage() throws {
        let status = try appState.session.require().status()
        if !status.initialized {
            stage = .setup
            return
        }
        if !status.unlocked {
            appState.clearUnlockedState()
            stage = .locked
            refreshWrapFlags()
            return
        }
        stage = .unlocked
        try appState.library.reload()
        refreshWrapFlags()
    }

    func createVault(password: String, confirm: String) {
        if let problem = NewPassword(password: password, confirmation: confirm).problem {
            appState.errorMessage = problem
            return
        }
        appState.session.performAsync { vault in
            try vault.create(password: password)
            return (try LibrarySnapshot(vault), try? vault.generateRecoveryCode())
        } onSuccess: { [weak self] snapshot, recoveryKey in
            guard let self else { return }
            appState.library.apply(snapshot)
            refreshWrapFlags()
            markRecoveryKeyMissing()
            var flow = OnboardingFlow(offersTouchID: BiometricUnlock.isAvailable)
            flow.vaultCreated(recoveryKey: recoveryKey)
            onboarding = flow
            stage = .unlocked
            appState.library.selectFirstIfNeeded()
        }
    }

    func continueOnboarding() {
        guard var flow = onboarding, flow.canContinue else { return }
        guard flow.step != .done else {
            onboarding = nil
            return
        }
        if flow.step == .recoveryKey {
            confirmRecoveryKeyStored()
        }
        flow.advance()
        onboarding = flow
    }

    func unlock(password: String) {
        appState.session.performAsync { vault in
            try Self.unlockAndLoad(vault) { try vault.unlock(password: password) }
        } onSuccess: { [weak self] snapshot in
            self?.finishUnlock(with: snapshot, promptRecovery: true)
        }
    }

    func unlockWithRecovery(_ code: String) {
        appState.session.performAsync { vault in
            try Self.unlockAndLoad(vault) { try vault.unlockWithRecovery(code: code) }
        } onSuccess: { [weak self] snapshot in
            self?.finishUnlock(with: snapshot, promptRecovery: false)
        }
    }

    func unlockWithBiometrics(
        for request: String? = nil,
        onFailure: @escaping @MainActor (Error) -> Void = { _ in }
    ) {
        guard stage == .locked, !appState.isBusy, canUnlockWithBiometrics else { return }
        let reason = request.map { String(localized: "unlock your vault because \($0)") }
            ?? String(localized: "unlock your Lockbox vault")
        let prompt = LAContext()
        biometricPrompt = prompt
        appState.session.performAsync { vault in
            let key = try BiometricUnlock.deviceKey(context: prompt, reason: reason)
            return try Self.unlockAndLoad(vault) { try vault.unlockWithDeviceKey(deviceKey: key) }
        } onSuccess: { [weak self] snapshot in
            self?.finishUnlock(with: snapshot, promptRecovery: true)
        } onFailure: { [weak self] error in
            let wasCancelled = self?.biometricPrompt !== prompt
            let error = wasCancelled ? LAError(.appCancel) : error
            self?.handleBiometricUnlockFailure(error)
            onFailure(error)
        }
    }

    func cancelBiometricUnlock() {
        biometricPrompt?.invalidate()
        biometricPrompt = nil
    }

    func changePassword(current: String, new: String) {
        guard onboarding == nil else { return }
        rotateCredentials { vault in
            try vault.changePassword(current: current, new: new)
            return nil
        }
    }

    func resetPassword(_ new: String) {
        rotateCredentials { vault in
            try vault.resetPassword(new: new)
            return nil
        }
    }

    func setUpRecoveryKey() {
        guard onboarding == nil else { return }
        refreshWrapFlags()
        guard hasRecovery else {
            appState.session.perform {
                showRecoveryKey(try appState.session.require().generateRecoveryCode())
            }
            return
        }
        guard let password = MacAlerts.promptReplaceRecovery() else { return }
        rotateCredentials { vault in
            try vault.replaceRecoveryCode(password: password)
        }
    }

    func enrollBiometrics(silent: Bool = false) {
        do {
            let key = try BiometricUnlock.enroll()
            try appState.session.require().enrollDeviceKey(deviceKey: key)
            hasDeviceKey = true
        } catch {
            BiometricUnlock.remove()
            hasDeviceKey = false
            if !silent {
                appState.errorMessage = String(localized: "Touch ID could not be turned on. Check Touch ID in System Settings and try again.")
            }
        }
    }

    func disableBiometrics() {
        BiometricUnlock.remove()
        try? appState.session.vault?.disableDeviceKey()
        hasDeviceKey = false
    }

    func setBiometricsEnabled(_ enabled: Bool) {
        if enabled {
            enrollBiometrics()
        } else {
            disableBiometrics()
        }
    }

    private func refreshWrapFlags() {
        guard let status = try? appState.session.vault?.status() else { return }
        hasRecovery = status.hasRecovery
        hasDeviceKey = status.hasDeviceKey
    }

    private func handleBiometricUnlockFailure(_ error: Error) {
        if BiometricUnlock.isCancellation(error) { return }
        if error is LAError {
            appState.errorMessage = String(localized: "Touch ID is unavailable right now. Use your password.")
        } else if BiometricUnlock.requiresReenrollment(after: error) {
            disableBiometrics()
            appState.errorMessage = String(localized: "Touch ID needs to be set up again in Settings.")
        } else {
            appState.errorMessage = VaultSession.message(for: error)
        }
    }

    private func rotateCredentials(_ rotate: @escaping @Sendable (Vault) throws -> String?) {
        let reenrollBiometrics = canUnlockWithBiometrics
        appState.session.performAsync { vault in
            if let recoveryCode = try rotate(vault) {
                return Result<String, Error>.success(recoveryCode)
            }
            return Result { try vault.generateRecoveryCode() }
        } onSuccess: { [weak self] newRecoveryKey in
            guard let self else { return }
            needsPasswordReset = false
            refreshWrapFlags()
            if reenrollBiometrics, stage == .unlocked {
                enrollBiometrics(silent: true)
            } else {
                BiometricUnlock.remove()
                hasDeviceKey = false
            }
            guard stage == .unlocked, case .success(let code) = newRecoveryKey else {
                markRecoveryKeyMissing()
                if stage == .unlocked {
                    appState.errorMessage = String(localized: "Your password was changed, but a new recovery key could not be created. Generate one in Settings.")
                }
                return
            }
            showRecoveryKey(code)
        }
    }

    private func showRecoveryKey(_ code: String) {
        hasRecovery = true
        markRecoveryKeyMissing()
        activeSheet = .recoveryKey(code)
    }

    private func markRecoveryKeyMissing() {
        UserDefaults.standard.set(true, forKey: PreferenceKey.recoveryKeyMissing)
    }

    func confirmRecoveryKeyStored() {
        UserDefaults.standard.removeObject(forKey: PreferenceKey.recoveryKeyMissing)
        activeSheet = nil
    }

    nonisolated private static func unlockAndLoad(
        _ vault: Vault,
        unlock: () throws -> Void
    ) throws -> LibrarySnapshot {
        try unlock()
        do {
            return try LibrarySnapshot(vault)
        } catch {
            vault.lock()
            throw error
        }
    }

    private func finishUnlock(with snapshot: LibrarySnapshot, promptRecovery: Bool) {
        withTransaction(\.disablesAnimations, true) {
            appState.library.apply(snapshot)
            appState.library.restoreSessionState()
            appState.library.selectFirstIfNeeded()
        }
        needsPasswordReset = !promptRecovery
        stage = .unlocked
        refreshWrapFlags()
        afterSessionWork { [weak self] in
            guard let self else { return }
            if promptRecovery {
                promptRecoverySetupIfNeeded()
            } else {
                activeSheet = .resetPassword
            }
        }
    }

    private func afterSessionWork(_ work: @escaping @MainActor () -> Void) {
        DispatchQueue.main.async { [weak self] in
            guard self?.stage == .unlocked else { return }
            work()
        }
    }

    private func enforcePasswordReset() {
        DispatchQueue.main.async {
            if self.activeSheet == nil, self.needsPasswordReset, self.stage == .unlocked {
                self.activeSheet = .resetPassword
            }
        }
    }

    private func promptRecoverySetupIfNeeded() {
        let defaults = UserDefaults.standard
        let keyMissing = defaults.bool(forKey: PreferenceKey.recoveryKeyMissing)
        guard keyMissing || (!hasRecovery && !defaults.bool(forKey: PreferenceKey.recoveryPromptDismissed))
        else { return }
        NSApp.activate(ignoringOtherApps: true)
        switch MacAlerts.confirmRecoverySetup() {
        case .setUp:
            setUpRecoveryKey()
        case .later where !keyMissing:
            defaults.set(true, forKey: PreferenceKey.recoveryPromptDismissed)
        case .later, .dismissed:
            break
        }
    }
}
