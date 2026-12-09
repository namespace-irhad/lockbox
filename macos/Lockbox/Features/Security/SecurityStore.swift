import AppKit
import Combine
import LocalAuthentication

enum VaultStage {
    case setup
    case locked
    case unlocked
}

@MainActor
final class SecurityStore: ObservableObject {
    @Published var stage: VaultStage = .setup {
        didSet { stageChanged.send(stage) }
    }
    @Published var activeSheet: SecuritySheet? {
        didSet { enforcePasswordReset() }
    }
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
            return try LibrarySnapshot(vault)
        } onSuccess: { [weak self] snapshot in
            guard let self else { return }
            appState.library.apply(snapshot)
            stage = .unlocked
            appState.library.selectFirstIfNeeded()
            offerBiometricsAtSetup()
            guard stage == .unlocked else { return }
            generateRecoveryCode()
        }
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
        for requester: String? = nil,
        onFailure: @escaping @MainActor (Error) -> Void = { _ in }
    ) {
        guard stage == .locked, !appState.isBusy, canUnlockWithBiometrics else { return }
        let reason = requester.map { String(localized: "unlock your vault for the command-line tool “\($0)”") }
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
        rotateCredentials { vault in
            try vault.changePassword(current: current, new: new)
        }
    }

    func resetPassword(_ new: String) {
        rotateCredentials { vault in
            try vault.resetPassword(new: new)
        }
    }

    func generateRecoveryCode() {
        appState.session.perform {
            showRecoveryKey(try appState.session.require().generateRecoveryCode())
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

    private func rotateCredentials(_ rotate: @escaping @Sendable (Vault) throws -> Void) {
        let reenrollBiometrics = canUnlockWithBiometrics
        appState.session.performAsync { vault in
            try rotate(vault)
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
                UserDefaults.standard.set(true, forKey: PreferenceKey.recoveryKeyMissing)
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
        UserDefaults.standard.removeObject(forKey: PreferenceKey.recoveryKeyMissing)
        activeSheet = .recoveryKey(code)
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
        appState.library.apply(snapshot)
        needsPasswordReset = !promptRecovery
        stage = .unlocked
        refreshWrapFlags()
        appState.library.restoreSessionState()
        appState.library.selectFirstIfNeeded()
        if promptRecovery {
            promptRecoverySetupIfNeeded()
        } else {
            DispatchQueue.main.async {
                self.activeSheet = .resetPassword
            }
        }
    }

    private func offerBiometricsAtSetup() {
        guard BiometricUnlock.isAvailable else { return }
        NSApp.activate(ignoringOtherApps: true)
        let accepted = MacAlerts.confirm(
            title: String(localized: "Use Touch ID to unlock Lockbox?"),
            message: String(localized: "You can change this later in Settings."),
            action: String(localized: "Use Touch ID"),
            cancel: String(localized: "Not Now")
        )
        guard accepted, stage == .unlocked else { return }
        enrollBiometrics()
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
            generateRecoveryCode()
        case .later where !keyMissing:
            defaults.set(true, forKey: PreferenceKey.recoveryPromptDismissed)
        case .later, .dismissed:
            break
        }
    }
}
