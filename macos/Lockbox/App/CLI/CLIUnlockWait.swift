import Foundation

@MainActor
final class CLIUnlockWait {
    enum Outcome {
        case unlocked
        case dismissed
        case timedOut
    }

    struct Prompt {
        let present: (_ requester: String, _ onDismiss: @escaping () -> Void) -> Void
        let cancel: () -> Void
    }

    private let timeout: TimeInterval
    private let cooldown: TimeInterval
    private let prompt: Prompt
    private var waiters: [(Outcome) -> Void] = []
    private var deadline: DispatchWorkItem?
    private var quietUntil = Date.distantPast
    private var round = 0

    init(timeout: TimeInterval = 60, cooldown: TimeInterval = 30, prompt: Prompt) {
        self.timeout = timeout
        self.cooldown = cooldown
        self.prompt = prompt
    }

    func wait(for requester: String, _ completion: @escaping (Outcome) -> Void) {
        guard Date() >= quietUntil else {
            completion(.dismissed)
            return
        }
        waiters.append(completion)
        guard waiters.count == 1 else { return }
        let round = round
        let deadline = DispatchWorkItem { [weak self] in
            self?.finish(.timedOut, round: round)
        }
        self.deadline = deadline
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout, execute: deadline)
        prompt.present(requester) { [weak self] in
            self?.finish(.dismissed, round: round)
        }
    }

    func unlocked() {
        quietUntil = .distantPast
        answer(.unlocked)
    }

    private func finish(_ outcome: Outcome, round: Int) {
        guard round == self.round else { return }
        quietUntil = Date().addingTimeInterval(cooldown)
        answer(outcome)
        if outcome == .timedOut {
            prompt.cancel()
        }
    }

    private func answer(_ outcome: Outcome) {
        round += 1
        deadline?.cancel()
        deadline = nil
        let waiting = waiters
        waiters = []
        waiting.forEach { $0(outcome) }
    }
}
