import AppKit

@MainActor
final class ClipboardService: ObservableObject {
    enum Mark: Equatable {
        case none
        case field(UUID)
        case oneTimeCode(UUID)
        case variable(String)
        case version(String)
        case body
        case all
        case pastedText
        case generatedPassword
        case recoveryKey
    }

    struct Toast: Equatable {
        let label: String?
        let clearSeconds: Int
        let sequence: Int
    }

    struct Countdown: Equatable {
        let mark: Mark
        let clearsAt: Date
        let total: TimeInterval
    }

    private static let flashDuration: Duration = .seconds(1.5)
    private static let toastDuration: Duration = .seconds(2.6)

    @Published private var flashed: Mark = .none
    @Published private(set) var toast: Toast?
    @Published private(set) var countdown: Countdown?

    private(set) static var clearSeconds = 0

    var selectedSecretId: @MainActor () -> String? = { nil }

    static func setClearDelay(seconds: Int) {
        clearSeconds = seconds
        UserDefaults.standard.set(seconds, forKey: PreferenceKey.clipboardClearSeconds)
    }

    private let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
    private var changeCount = 0
    private var toastSequence = 0
    private var copiedFromSecretId: String?
    private var pendingClear = DelayedAction()
    private var pendingFlashReset = DelayedAction()
    private var pendingToastDismissal = DelayedAction()

    init() {
        Self.clearSeconds = UserDefaults.standard.integer(forKey: PreferenceKey.clipboardClearSeconds)
    }

    @discardableResult
    func copy(_ text: String, mark: Mark, label: String? = nil) -> Bool {
        guard writeToThisMacOnly(text) else { return false }
        copiedFromSecretId = selectedSecretId()
        flashed = mark
        let seconds = Self.clearSeconds
        if seconds > 0 {
            let total = TimeInterval(seconds)
            countdown = Countdown(mark: mark, clearsAt: Date().addingTimeInterval(total), total: total)
            pendingClear.schedule(after: .seconds(seconds)) { [weak self] in
                self?.clearIfOurs()
            }
        } else {
            countdown = nil
            pendingClear.cancel()
        }
        pendingFlashReset.schedule(after: Self.flashDuration) { [weak self] in
            self?.flashed = .none
        }
        toastSequence += 1
        toast = Toast(label: label, clearSeconds: seconds, sequence: toastSequence)
        pendingToastDismissal.schedule(after: Self.toastDuration) { [weak self] in
            self?.toast = nil
        }
        return true
    }

    func clearIfOurs() {
        let pasteboard = NSPasteboard.general
        if changeCount != 0, pasteboard.changeCount == changeCount {
            pasteboard.clearContents()
        }
        changeCount = 0
        pendingClear.cancel()
        countdown = nil
    }

    func reset() {
        clearIfOurs()
        pendingFlashReset.cancel()
        pendingToastDismissal.cancel()
        flashed = .none
        toast = nil
    }

    func justCopied(_ mark: Mark) -> Bool {
        isCurrent(mark) && flashed == mark
    }

    func countdown(for mark: Mark) -> Countdown? {
        isCurrent(mark) && countdown?.mark == mark ? countdown : nil
    }

    private func isCurrent(_ mark: Mark) -> Bool {
        mark != .none && copiedFromSecretId == selectedSecretId()
    }

    private func writeToThisMacOnly(_ text: String) -> Bool {
        let pasteboard = NSPasteboard.general
        pasteboard.prepareForNewContents(with: .currentHostOnly)
        let written = pasteboard.setString(text, forType: .string)
            && pasteboard.setString("", forType: concealedType)
        guard written else {
            pasteboard.clearContents()
            changeCount = 0
            return false
        }
        changeCount = pasteboard.changeCount
        return true
    }
}
