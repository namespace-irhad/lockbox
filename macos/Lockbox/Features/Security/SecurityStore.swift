import AppKit
import Foundation
import LocalAuthentication

enum VaultStage {
    case setup
    case locked
    case unlocked
}

final class SecurityStore: ObservableObject {
    @Published var stage: VaultStage = .setup {
        didSet { onStageChange?(stage) }
    }
    @Published var activeSheet: SecuritySheet? {
        didSet { enforcePasswordReset() }
    }
    @Published private(set) var hasRecovery = false
    @Published private(set) var hasDeviceKey = false

    var onStageChange: ((VaultStage) -> Void)?
    var hasAutoPrompted = false
    var needsPasswordReset = false
    var pendingLock: AutoLockController.LockReason?

    private static let recoveryPromptDismissedKey = "recoveryPromptDismissed"
    private static let recoveryKeyMissingKey = "recoveryKeyMissing"

    private struct UnlockSnapshot {
        let secrets: [SecretSummary]
        let archived: [SecretSummary]
        let trashed: [SecretSummary]
    }

    private unowned let appState: AppState

    init(appState: AppState) {
        self.appState = appState
    }

    func refreshStage() throws {
        let status = try appState.session.require().status()
        if !status.initialized {
            stage = .setup
            return
        }
        if !status.unlocked {
            appState.resetForLock()
            stage = .locked
            refreshWrapFlags()
            return
        }
        stage = .unlocked
        try appState.library.reload()
        refreshWrapFlags()
    }

    func createVault(password: String, confirm: String) {
        guard password.count >= AppState.minimumPasswordLength else {
            appState.errorMessage = AppState.minimumPasswordMessage
            return
        }
        guard password == confirm else {
            appState.errorMessage = String(localized: "Passwords do not match.")
            return
        }
        appState.session.performAsync { vault in
            try vault.create(password: password)
            return try vault.listSecrets()
        } onSuccess: { [weak self] secrets in
            guard let self else { return }
            self.appState.library.secrets = secrets
            self.stage = .unlocked
            self.appState.library.selectFirstIfNeeded()
            self.offerBiometricsAtSetup()
            guard self.stage == .unlocked else { return }
            self.generateRecoveryCode()
        }
    }

    func unlock(password: String) {
        appState.session.performAsync { vault in
            try Self.openSession(vault) { try vault.unlock(password: password) }
        } onSuccess: { [weak self] snapshot in
            self?.finishUnlock(with: snapshot, promptRecovery: true)
        }
    }

    func unlockWithRecovery(_ code: String) {
        appState.session.performAsync { vault in
            try Self.openSession(vault) { try vault.unlockWithRecovery(code: code) }
        } onSuccess: { [weak self] snapshot in
            self?.finishUnlock(with: snapshot, promptRecovery: false)
        }
    }

    func unlockWithBiometrics() {
        guard stage == .locked, !appState.isBusy, hasDeviceKey, BiometricUnlock.isEnrolled
        else { return }
        appState.session.performAsync { vault in
            let key = try BiometricUnlock.deviceKey()
            return try Self.openSession(vault) { try vault.unlockWithDeviceKey(deviceKey: key) }
        } onSuccess: { [weak self] snapshot in
            self?.finishUnlock(with: snapshot, promptRecovery: true)
        } onFailure: { [weak self] error in
            guard let self else { return }
            if BiometricUnlock.isCancellation(error) { return }
            if error is LAError {
                self.appState.errorMessage = String(localized: "Touch ID is unavailable right now. Use your password.")
                return
            }
            guard BiometricUnlock.isKeyInvalidated(error) else {
                self.appState.errorMessage = VaultSession.message(for: error)
                return
            }
            BiometricUnlock.remove()
            try? self.appState.session.vault?.disableDeviceKey()
            self.hasDeviceKey = false
            self.appState.errorMessage = String(localized: "Touch ID needs to be set up again in Settings.")
        }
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
            let code = try self.appState.session.require().generateRecoveryCode()
            self.hasRecovery = true
            UserDefaults.standard.removeObject(forKey: Self.recoveryKeyMissingKey)
            self.activeSheet = .recoveryKey(code)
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
                appState.errorMessage = String(localized: "Touch ID could not be enabled.")
            }
        }
    }

    func disableBiometrics() {
        BiometricUnlock.remove()
        try? appState.session.vault?.disableDeviceKey()
        hasDeviceKey = false
    }

    func refreshWrapFlags() {
        guard let status = try? appState.session.vault?.status() else { return }
        hasRecovery = status.hasRecovery
        hasDeviceKey = status.hasDeviceKey
    }

    // Rotation drops the old recovery wrap, so a new key is generated in the same
    // background pass. If that fails or the vault locks first, the next unlock asks again.
    private func rotateCredentials(_ operation: @escaping (Vault) throws -> Void) {
        let reenrollBiometrics = hasDeviceKey && BiometricUnlock.isEnrolled
        appState.session.performAsync { vault in
            try operation(vault)
            return Result { try vault.generateRecoveryCode() }
        } onSuccess: { [weak self] recovery in
            guard let self else { return }
            self.needsPasswordReset = false
            self.refreshWrapFlags()
            if reenrollBiometrics, self.stage == .unlocked {
                self.enrollBiometrics(silent: true)
            } else {
                BiometricUnlock.remove()
                self.hasDeviceKey = false
            }
            guard self.stage == .unlocked, case .success(let code) = recovery else {
                UserDefaults.standard.set(true, forKey: Self.recoveryKeyMissingKey)
                if self.stage == .unlocked {
                    self.appState.errorMessage = String(localized: "Your password was changed, but a new recovery key could not be created. Generate one in Settings.")
                }
                return
            }
            self.hasRecovery = true
            UserDefaults.standard.removeObject(forKey: Self.recoveryKeyMissingKey)
            self.activeSheet = .recoveryKey(code)
        }
    }

    private static func openSession(
        _ vault: Vault,
        unlock: () throws -> Void
    ) throws -> UnlockSnapshot {
        try unlock()
        do {
            return UnlockSnapshot(
                secrets: try vault.listSecrets(),
                archived: try vault.listArchive(),
                trashed: try vault.listTrash()
            )
        } catch {
            vault.lock()
            throw error
        }
    }

    private func finishUnlock(with snapshot: UnlockSnapshot, promptRecovery: Bool) {
        appState.library.secrets = snapshot.secrets
        appState.library.archived = snapshot.archived
        appState.library.trashed = snapshot.trashed
        needsPasswordReset = !promptRecovery
        stage = .unlocked
        refreshWrapFlags()
        appState.library.restoreSessionState()
        appState.library.selectFirstIfNeeded()
        if promptRecovery {
            maybePromptRecoverySetup()
        } else {
            DispatchQueue.main.async {
                self.activeSheet = .resetPassword
            }
        }
    }

    private func offerBiometricsAtSetup() {
        guard BiometricUnlock.isAvailable else { return }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = String(localized: "Use Touch ID to unlock Lockbox?")
        alert.informativeText = String(localized: "You can change this later in Settings.")
        alert.addButton(withTitle: String(localized: "Use Touch ID"))
        alert.addButton(withTitle: String(localized: "Not Now"))
        guard MacAlerts.present(alert) == .alertFirstButtonReturn, stage == .unlocked else { return }
        enrollBiometrics()
    }

    private func enforcePasswordReset() {
        DispatchQueue.main.async {
            if self.activeSheet == nil, self.needsPasswordReset, self.stage == .unlocked {
                self.activeSheet = .resetPassword
            }
        }
    }

    private func maybePromptRecoverySetup() {
        let defaults = UserDefaults.standard
        let keyMissing = defaults.bool(forKey: Self.recoveryKeyMissingKey)
        guard keyMissing || (!hasRecovery && !defaults.bool(forKey: Self.recoveryPromptDismissedKey))
        else { return }
        NSApp.activate(ignoringOtherApps: true)
        guard let wantsSetup = MacAlerts.confirmRecoverySetup() else { return }
        if wantsSetup {
            generateRecoveryCode()
        } else if !keyMissing {
            defaults.set(true, forKey: Self.recoveryPromptDismissedKey)
        }
    }
}
