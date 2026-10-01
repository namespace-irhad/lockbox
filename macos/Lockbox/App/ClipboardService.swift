import AppKit

final class ClipboardService: ObservableObject {
    enum Mark: Equatable {
        case none
        case field(UUID)
        case all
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

    static let clearSecondsKey = "clipboardClearSeconds"
    static let defaultClearSeconds = 30
    static let flashSeconds: TimeInterval = 1.5
    private static let toastSeconds: TimeInterval = 2.6

    @Published private(set) var copiedFieldId: UUID?
    @Published private(set) var copiedAll = false
    @Published private(set) var toast: Toast?
    @Published private(set) var countdown: Countdown?

    static var clearSeconds: Int {
        UserDefaults.standard.object(forKey: clearSecondsKey) as? Int ?? defaultClearSeconds
    }

    private let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
    private var changeCount = 0
    private var clearTimer: Timer?
    private var flashTimer: Timer?
    private var toastTimer: Timer?

    func copy(_ text: String, mark: Mark, label: String? = nil) {
        let pasteboard = NSPasteboard.general
        // Clears and keeps the contents off Universal Clipboard; declareTypes would clear again and drop the option.
        pasteboard.prepareForNewContents(with: .currentHostOnly)
        pasteboard.setString(text, forType: .string)
        pasteboard.setString("", forType: concealedType)
        changeCount = pasteboard.changeCount
        switch mark {
        case .none:
            copiedFieldId = nil
            copiedAll = false
        case .field(let id):
            copiedFieldId = id
            copiedAll = false
        case .all:
            copiedFieldId = nil
            copiedAll = true
        }
        let seconds = Self.clearSeconds
        if seconds > 0 {
            let total = TimeInterval(seconds)
            countdown = Countdown(mark: mark, clearsAt: Date().addingTimeInterval(total), total: total)
            schedule(&clearTimer, after: total) { [weak self] in
                self?.clearIfOurs()
            }
        } else {
            countdown = nil
            clearTimer?.invalidate()
            clearTimer = nil
        }
        schedule(&flashTimer, after: Self.flashSeconds) { [weak self] in
            self?.copiedFieldId = nil
            self?.copiedAll = false
        }
        showToast(Toast(label: label, clearSeconds: seconds))
    }

    func clearIfOurs() {
        let pasteboard = NSPasteboard.general
        if changeCount != 0, pasteboard.changeCount == changeCount {
            pasteboard.clearContents()
        }
        changeCount = 0
        clearTimer?.invalidate()
        clearTimer = nil
        countdown = nil
    }

    func countdown(for mark: Mark) -> Countdown? {
        countdown?.mark == mark ? countdown : nil
    }

    private func showToast(_ value: Toast) {
        toast = value
        schedule(&toastTimer, after: Self.toastSeconds) { [weak self] in
            self?.toast = nil
        }
    }

    private func schedule(
        _ timer: inout Timer?,
        after seconds: TimeInterval,
        _ body: @escaping () -> Void
    ) {
        timer?.invalidate()
        let next = Timer(timeInterval: seconds, repeats: false) { _ in body() }
        RunLoop.main.add(next, forMode: .common)
        timer = next
    }
}
