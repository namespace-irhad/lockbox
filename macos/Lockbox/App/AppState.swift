import AppKit
import Combine

@MainActor
final class AppState: ObservableObject {
    private static let recoverySheetGraceInTimeouts = 2.0

    @Published var isBusy = false
    @Published var errorMessage: String?
    @Published private(set) var lockNotice: String?

    let clipboard = ClipboardService()
    let session = VaultSession()
    let cliAccess = CLIAccess()
    let cliApproval = CLIApproval()
    let cliAccessLog = CLIAccessLog()
    let vaultPath = AppPaths.vaultFile.path
    private(set) var security: SecurityStore!
    private(set) var library: SecretLibraryStore!
    private(set) var editor: EditorStore!

    private var manualLockPending = false
    private var idleLockDeferredSince: Date?
    private var idleLockPause = IdleLockPause()
    private var cancellables: Set<AnyCancellable> = []

    init() {
        security = SecurityStore(appState: self)
        library = SecretLibraryStore(appState: self)
        editor = EditorStore(appState: self)
        clipboard.selectedSecretId = { [weak self] in
            self?.library.selectedId
        }
        session.onBusyChanged = { [weak self] busy in
            self?.isBusy = busy
        }
        session.onError = { [weak self] message in
            self?.errorMessage = message
        }
        session.onSettled = { [weak self] in
            self?.firePendingLock()
        }
        Publishers.CombineLatest(security.$activeSheet, security.$onboarding.map { $0?.step }.removeDuplicates())
            .sink { [weak self] sheet, onboardingStep in
                let defers = Self.defersIdleLock(sheet: sheet, onboardingStep: onboardingStep)
                self?.idleLockDeferredSince = defers ? Date() : nil
            }
            .store(in: &cancellables)
    }

    func bootstrap() {
        do {
            try FileManager.default.createDirectory(
                at: AppPaths.supportDirectory,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o700],
                ofItemAtPath: AppPaths.supportDirectory.path
            )
            try session.open(path: vaultPath)
            try security.refreshStage()
        } catch {
            errorMessage = VaultSession.message(for: error)
        }
    }

    func lock() {
        if isBusy {
            manualLockPending = true
            return
        }
        guard confirmLeaveEditor() else { return }
        performLock()
    }

    func forceLock(reason: AutoLockController.LockReason) {
        guard security.stage == .unlocked || isBusy else { return }
        if reason == .idle, recoverySheetDefersIdleLock || idleLockPause.holds() {
            return
        }
        if MacAlerts.isPresenting {
            NSApp.abortModal()
        }
        if isBusy {
            security.pendingLock = reason
            return
        }
        guard security.stage == .unlocked else { return }
        var edits: EditsAtLock?
        if editor.isDirty {
            if library.selectedChangedExternally {
                edits = .discardedAfterOutsideChange
            } else if editor.canSave, saveCurrentDraft() {
                edits = .saved
            } else {
                edits = .discarded
            }
        }
        performLock()
        lockNotice = Self.lockNotice(reason: reason, edits: edits)
    }

    func clearUnlockedState() {
        security.pendingLock = nil
        manualLockPending = false
        clipboard.reset()
        library.clear()
        errorMessage = nil
    }

    private var recoverySheetDefersIdleLock: Bool {
        guard let idleLockDeferredSince else { return false }
        let grace = TimeInterval(AutoLockController.timeoutSeconds) * Self.recoverySheetGraceInTimeouts
        return Date().timeIntervalSince(idleLockDeferredSince) < grace
    }

    func pauseIdleLock() {
        idleLockPause.start()
    }

    private static func defersIdleLock(sheet: SecuritySheet?, onboardingStep: OnboardingStep?) -> Bool {
        switch sheet {
        case .recoveryKey, .resetPassword:
            true
        case .recoveryUnlock, .changePassword, nil:
            onboardingStep == .recoveryKey
        }
    }

    private func performLock() {
        security.needsPasswordReset = false
        security.activeSheet = nil
        security.hasAutoPrompted = true
        idleLockPause.end()
        library.stashSessionState()
        session.vault?.lock()
        clearUnlockedState()
        security.stage = .locked
        lockNotice = nil
    }

    private func firePendingLock() {
        if manualLockPending {
            manualLockPending = false
            lock()
            return
        }
        guard let reason = security.pendingLock else { return }
        security.pendingLock = nil
        forceLock(reason: reason)
    }

    private static func lockNotice(reason: AutoLockController.LockReason, edits: EditsAtLock?) -> String {
        var lines: [String] = []
        switch reason {
        case .idle:
            let idle = Duration.seconds(AutoLockController.timeoutSeconds)
                .formatted(.units(allowed: [.hours, .minutes], width: .wide))
            lines.append(String(localized: "Locked after \(idle) idle"))
        case .screenLock:
            lines.append(String(localized: "Locked when the screen locked"))
        }
        switch edits {
        case .saved:
            lines.append(String(localized: "Your edits were saved."))
        case .discarded:
            lines.append(String(localized: "Unsaved edits could not be kept and were discarded."))
        case .discardedAfterOutsideChange:
            lines.append(String(localized: "Unsaved edits were discarded because the secret was changed outside Lockbox."))
        case nil:
            break
        }
        return lines.joined(separator: "\n")
    }
}

private enum EditsAtLock {
    case saved
    case discarded
    case discardedAfterOutsideChange
}
