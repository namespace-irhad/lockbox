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
    private var sheetShownAt: Date?
    private var cancellables: Set<AnyCancellable> = []

    init() {
        security = SecurityStore(appState: self)
        library = SecretLibraryStore(appState: self)
        editor = EditorStore(appState: self)
        session.onBusyChanged = { [weak self] busy in
            self?.isBusy = busy
        }
        session.onError = { [weak self] message in
            self?.errorMessage = message
        }
        session.onSettled = { [weak self] in
            self?.firePendingLock()
        }
        security.$activeSheet
            .sink { [weak self] sheet in
                self?.sheetShownAt = sheet == nil ? nil : Date()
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
        guard security.stage == .unlocked else { return }
        if reason == .idle, recoverySheetDefersIdleLock {
            return
        }
        if isBusy {
            security.pendingLock = reason
            return
        }
        if MacAlerts.isPresenting {
            NSApp.abortModal()
        }
        var savedTitle: String?
        var discardedEdits = false
        if editor.isDirty {
            if editor.canSave, saveCurrentDraft() {
                savedTitle = editor.draft.title
            } else {
                discardedEdits = true
            }
        }
        performLock()
        lockNotice = Self.lockNotice(reason: reason, savedTitle: savedTitle, discardedEdits: discardedEdits)
    }

    func clearUnlockedState() {
        security.pendingLock = nil
        manualLockPending = false
        clipboard.clearIfOurs()
        library.clear()
        errorMessage = nil
    }

    private var recoverySheetDefersIdleLock: Bool {
        switch security.activeSheet {
        case .recoveryKey, .resetPassword:
            guard let sheetShownAt else { return true }
            let grace = TimeInterval(AutoLockController.timeoutSeconds) * Self.recoverySheetGraceInTimeouts
            return Date().timeIntervalSince(sheetShownAt) < grace
        default:
            return false
        }
    }

    private func performLock() {
        flagUnconfirmedRecoveryKey()
        security.needsPasswordReset = false
        security.activeSheet = nil
        security.hasAutoPrompted = true
        library.stashSessionState()
        session.vault?.lock()
        clearUnlockedState()
        security.stage = .locked
        lockNotice = nil
    }

    private func flagUnconfirmedRecoveryKey() {
        if case .recoveryKey = security.activeSheet {
            UserDefaults.standard.set(true, forKey: PreferenceKey.recoveryKeyMissing)
        }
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

    private static func lockNotice(
        reason: AutoLockController.LockReason,
        savedTitle: String?,
        discardedEdits: Bool
    ) -> String {
        var lines: [String] = []
        switch reason {
        case .idle:
            let idle = Duration.seconds(AutoLockController.timeoutSeconds)
                .formatted(.units(allowed: [.hours, .minutes], width: .wide))
            lines.append(String(localized: "Locked after \(idle) idle"))
        case .screenLock:
            lines.append(String(localized: "Locked when the screen locked"))
        }
        if let savedTitle {
            lines.append(String(localized: "Your edits to “\(savedTitle)” were saved."))
        } else if discardedEdits {
            lines.append(String(localized: "Unsaved edits could not be kept and were discarded."))
        }
        return lines.joined(separator: "\n")
    }
}
