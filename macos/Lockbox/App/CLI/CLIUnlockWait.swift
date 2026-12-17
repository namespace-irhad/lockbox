import Foundation

@MainActor
final class CLIUnlockWait {
    enum Outcome {
        case unlocked
        case dismissed
        case timedOut
    }

    struct Prompt {
        let present: (_ requests: CLIPendingRequests, _ onDismiss: @escaping () -> Void) -> Void
        let cancel: () -> Void
    }

    private let timeout: TimeInterval
    private let cooldown: TimeInterval
    private let prompt: Prompt
    private var pending = CLIPendingRequests()
    private var waiters: [(Outcome) -> Void] = []
    private var deadline: DispatchWorkItem?
    private var quietUntil = Date.distantPast
    private var round = 0

    init(timeout: TimeInterval = 60, cooldown: TimeInterval = 30, prompt: Prompt) {
        self.timeout = timeout
        self.cooldown = cooldown
        self.prompt = prompt
    }

    func wait(for summary: CLIRequestSummary, _ completion: @escaping (Outcome) -> Void) {
        guard Date() >= quietUntil else {
            completion(.dismissed)
            return
        }
        if waiters.isEmpty {
            pending = CLIPendingRequests()
        }
        waiters.append(completion)
        pending.add(summary)
        guard waiters.count == 1 else { return }
        let round = round
        let deadline = DispatchWorkItem { [weak self] in
            self?.finish(.timedOut, round: round)
        }
        self.deadline = deadline
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout, execute: deadline)
        prompt.present(pending) { [weak self] in
            self?.finish(.dismissed, round: round)
        }
    }

    func unlocked(approvingPromptCaller approve: (String) -> Void = { _ in }, keepingUnlocked keep: () -> Void = {}) {
        quietUntil = .distantPast
        if pending.isAuthenticatingHere, let caller = pending.first?.caller {
            approve(caller)
        }
        if pending.isAuthenticatingHere, pending.keepsUnlocked {
            keep()
        }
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
        pending.clear()
        waiting.forEach { $0(outcome) }
    }
}
