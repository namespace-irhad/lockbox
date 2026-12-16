import Foundation

@MainActor
final class TimedReveal<ID: Hashable>: ObservableObject {
    private let duration: Duration = .seconds(10)

    @Published private(set) var revealedId: ID?
    private var focusedId: ID?
    private var pendingHide = DelayedAction()

    func isRevealed(_ id: ID) -> Bool {
        revealedId == id
    }

    func toggle(_ id: ID) {
        if revealedId == id {
            hide()
        } else {
            revealedId = id
            scheduleHide()
        }
    }

    func hide() {
        pendingHide.cancel()
        if revealedId != nil {
            revealedId = nil
        }
    }

    func setFocused(_ focused: Bool, on id: ID) {
        if focused {
            focusedId = id
            if revealedId == id {
                pendingHide.cancel()
            }
        } else {
            if focusedId == id {
                focusedId = nil
            }
            if revealedId == id {
                scheduleHide()
            }
        }
    }

    private func scheduleHide() {
        pendingHide.schedule(after: duration) { [weak self] in
            guard let self, revealedId != focusedId else { return }
            revealedId = nil
        }
    }
}
