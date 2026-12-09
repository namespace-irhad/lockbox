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

    static func setClearDelay(seconds: Int) {
        clearSeconds = seconds
        UserDefaults.standard.set(seconds, forKey: PreferenceKey.clipboardClearSeconds)
    }

    private let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
    private var changeCount = 0
    private var pendingClear = DelayedAction()
    private var pendingFlashReset = DelayedAction()
    private var pendingToastDismissal = DelayedAction()

    init() {
        Self.clearSeconds = UserDefaults.standard.integer(forKey: PreferenceKey.clipboardClearSeconds)
    }

    func copy(_ text: String, mark: Mark, label: String? = nil) {
        writeToThisMacOnly(text)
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
        toast = Toast(label: label, clearSeconds: seconds)
        pendingToastDismissal.schedule(after: Self.toastDuration) { [weak self] in
            self?.toast = nil
        }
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

    func justCopied(_ mark: Mark) -> Bool {
        mark != .none && flashed == mark
    }

    func countdown(for mark: Mark) -> Countdown? {
        mark != .none && countdown?.mark == mark ? countdown : nil
    }

    private func writeToThisMacOnly(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.prepareForNewContents(with: .currentHostOnly)
        pasteboard.setString(text, forType: .string)
        pasteboard.setString("", forType: concealedType)
        changeCount = pasteboard.changeCount
    }
}
