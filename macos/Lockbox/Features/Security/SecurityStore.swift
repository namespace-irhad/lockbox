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
            stage = .locked
            appState.library.secrets = []
            appState.library.clearSelection()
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
            self.generateRecoveryCode()
        }
    }

    func unlock(password: String) {
        appState.session.performAsync { vault in
            try vault.unlock(password: password)
            return try vault.listSecrets()
        } onSuccess: { [weak self] secrets in
            self?.finishUnlock(with: secrets)
        }
    }

    func unlockWithRecovery(_ code: String) {
        appState.session.performAsync { vault in
            try vault.unlockWithRecovery(code: code)
            return try vault.listSecrets()
        } onSuccess: { [weak self] secrets in
            guard let self else { return }
            self.appState.library.secrets = secrets
            self.loadTrash()
            self.needsPasswordReset = true
            self.stage = .unlocked
            self.refreshWrapFlags()
            self.appState.library.restoreSessionState()
            self.appState.library.selectFirstIfNeeded()
            DispatchQueue.main.async {
                self.activeSheet = .resetPassword
            }
        }
    }

    func unlockWithBiometrics() {
        guard stage == .locked, !appState.isBusy, hasDeviceKey, BiometricUnlock.isEnrolled
        else { return }
        appState.session.performAsync { vault in
            let key = try BiometricUnlock.deviceKey()
            try vault.unlockWithDeviceKey(deviceKey: key)
            return try vault.listSecrets()
        } onSuccess: { [weak self] secrets in
            self?.finishUnlock(with: secrets)
        } onFailure: { [weak self] error in
            guard let self else { return }
            if BiometricUnlock.isCancellation(error) { return }
            if error is LAError {
                self.appState.errorMessage = String(localized: "Touch ID is unavailable right now. Use your password.")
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

    private func rotateCredentials(_ operation: @escaping (Vault) throws -> Void) {
        let reenrollBiometrics = hasDeviceKey && BiometricUnlock.isEnrolled
        appState.session.performAsync { vault in
            try operation(vault)
            return try vault.generateRecoveryCode()
        } onSuccess: { [weak self] code in
            guard let self else { return }
            self.needsPasswordReset = false
            self.refreshWrapFlags()
            if reenrollBiometrics {
                self.enrollBiometrics(silent: true)
            } else {
                BiometricUnlock.remove()
                self.hasDeviceKey = false
            }
            self.hasRecovery = true
            self.activeSheet = .recoveryKey(code)
        }
    }

    private func finishUnlock(with secrets: [SecretSummary]) {
        appState.library.secrets = secrets
        loadTrash()
        stage = .unlocked
        refreshWrapFlags()
        appState.library.restoreSessionState()
        appState.library.selectFirstIfNeeded()
        maybePromptRecoverySetup()
    }

    private func loadTrash() {
        do {
            let vault = try appState.session.require()
            appState.library.archived = try vault.listArchive()
            appState.library.trashed = try vault.listTrash()
        } catch {
            appState.library.archived = []
            appState.library.trashed = []
            appState.errorMessage = VaultSession.message(for: error)
        }
    }

    private func enforcePasswordReset() {
        DispatchQueue.main.async {
            if self.activeSheet == nil, self.needsPasswordReset, self.stage == .unlocked {
                self.activeSheet = .resetPassword
            }
        }
    }

    private func maybePromptRecoverySetup() {
        guard !hasRecovery,
              !UserDefaults.standard.bool(forKey: Self.recoveryPromptDismissedKey)
        else { return }
        NSApp.activate(ignoringOtherApps: true)
        guard let wantsSetup = MacAlerts.confirmRecoverySetup() else { return }
        if wantsSetup {
            generateRecoveryCode()
        } else {
            UserDefaults.standard.set(true, forKey: Self.recoveryPromptDismissedKey)
        }
    }
}
