import AppKit

final class ClipboardService: ObservableObject {
    enum Mark {
        case none
        case field(UUID)
        case all
    }

    static let clearSeconds: TimeInterval = 30
    static let flashSeconds: TimeInterval = 1.5

    @Published private(set) var copiedFieldId: UUID?
    @Published private(set) var copiedAll = false

    private let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
    private var changeCount = 0
    private var clearTimer: Timer?
    private var flashTimer: Timer?

    func copy(_ text: String, mark: Mark) {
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
        clearTimer?.invalidate()
        flashTimer?.invalidate()
        clearTimer = Timer.scheduledTimer(
            withTimeInterval: Self.clearSeconds,
            repeats: false
        ) { [weak self] _ in
            DispatchQueue.main.async { self?.clearIfOurs() }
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
}
