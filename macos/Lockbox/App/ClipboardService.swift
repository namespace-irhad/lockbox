import AppKit

final class ClipboardService: ObservableObject {
    enum Mark {
        case none
        case field(UUID)
        case all
    }

    struct Toast: Equatable {
        let label: String?
        let clearSeconds: Int
    }

    static let clearSecondsKey = "clipboardClearSeconds"
    static let defaultClearSeconds = 30
    static let flashSeconds: TimeInterval = 1.5
    private static let toastSeconds: TimeInterval = 2.6

    @Published private(set) var copiedFieldId: UUID?
    @Published private(set) var copiedAll = false
    @Published private(set) var toast: Toast?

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
        pasteboard.clearContents()
        pasteboard.declareTypes([.string, concealedType], owner: nil)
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
        clearTimer?.invalidate()
        flashTimer?.invalidate()
        if seconds > 0 {
            clearTimer = Timer.scheduledTimer(
                withTimeInterval: TimeInterval(seconds),
                repeats: false
            ) { [weak self] _ in
                DispatchQueue.main.async { self?.clearIfOurs() }
            }
        }
        flashTimer = Timer.scheduledTimer(
            withTimeInterval: Self.flashSeconds,
            repeats: false
        ) { [weak self] _ in
            DispatchQueue.main.async {
                self?.copiedFieldId = nil
                self?.copiedAll = false
            }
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
    }

    private func showToast(_ value: Toast) {
        toast = value
        toastTimer?.invalidate()
        toastTimer = Timer.scheduledTimer(
            withTimeInterval: Self.toastSeconds,
            repeats: false
        ) { [weak self] _ in
            DispatchQueue.main.async { self?.toast = nil }
        }
    }
}
