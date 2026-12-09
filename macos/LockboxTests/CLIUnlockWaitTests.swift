import Foundation
import Testing

@MainActor
final class CLIUnlockWaitTests {
    private var requesters: [String] = []
    private var cancelledPrompts = 0
    private var dismissPrompt: () -> Void = {}
    private var outcomes: [CLIUnlockWait.Outcome] = []

    private func makeWait(timeout: TimeInterval = 60, cooldown: TimeInterval = 0) -> CLIUnlockWait {
        CLIUnlockWait(timeout: timeout, cooldown: cooldown, prompt: CLIUnlockWait.Prompt(
            present: { [self] requester, onDismiss in
                requesters.append(requester)
                dismissPrompt = onDismiss
            },
            cancel: { [self] in cancelledPrompts += 1 }
        ))
    }

    private func request(_ wait: CLIUnlockWait, from requester: String = "lockbox") {
        wait.wait(for: requester) { [self] in outcomes.append($0) }
    }

    @Test func concurrentRequestsShareOnePromptAndOneUnlock() {
        let wait = makeWait()
        request(wait)
        request(wait)
        request(wait)
        #expect(requesters == ["lockbox"])
        #expect(outcomes.isEmpty)

        wait.unlocked()
        #expect(outcomes == [.unlocked, .unlocked, .unlocked])
    }

    @Test func thePromptNamesTheToolThatAskedFirst() {
        let wait = makeWait()
        request(wait, from: "lockbox")
        request(wait, from: "other-tool")
        #expect(requesters == ["lockbox"])
    }

    @Test func dismissingThePromptFailsEveryWaitingRequest() {
        let wait = makeWait()
        request(wait)
        request(wait)
        dismissPrompt()
        #expect(outcomes == [.dismissed, .dismissed])
        #expect(cancelledPrompts == 0)
    }

    @Test func aRequestAfterTheCooldownPromptsAgain() {
        let wait = makeWait()
        request(wait)
        dismissPrompt()
        request(wait)
        #expect(requesters.count == 2)

        wait.unlocked()
        wait.unlocked()
        #expect(outcomes == [.dismissed, .unlocked])
    }

    @Test func requestsDuringTheCooldownFailAtOnceWithoutAPrompt() {
        let wait = makeWait(cooldown: 30)
        request(wait)
        dismissPrompt()
        request(wait)
        request(wait)
        #expect(requesters.count == 1)
        #expect(outcomes == [.dismissed, .dismissed, .dismissed])
    }

    @Test func unlockingEndsTheCooldown() {
        let wait = makeWait(cooldown: 30)
        request(wait)
        dismissPrompt()
        wait.unlocked()
        request(wait)
        #expect(requesters.count == 2)
    }

    @Test func aDismissalFromAnEarlierPromptDoesNotFailALaterRequest() {
        let wait = makeWait()
        request(wait)
        let dismissFirstPrompt = dismissPrompt
        wait.unlocked()
        request(wait)
        dismissFirstPrompt()
        #expect(outcomes == [.unlocked])

        dismissPrompt()
        #expect(outcomes == [.unlocked, .dismissed])
    }

    @Test func requestsTimeOutAndThePromptIsTakenDownWhenNobodyUnlocks() async throws {
        let wait = makeWait(timeout: 0.05, cooldown: 30)
        request(wait)
        request(wait)
        try await Task.sleep(for: .milliseconds(300))
        #expect(outcomes == [.timedOut, .timedOut])
        #expect(cancelledPrompts == 1)

        request(wait)
        #expect(requesters.count == 1)
        #expect(outcomes == [.timedOut, .timedOut, .dismissed])
    }

    @Test func anAnsweredRequestIsNotTimedOutLater() async throws {
        let wait = makeWait(timeout: 0.05)
        request(wait)
        wait.unlocked()
        try await Task.sleep(for: .milliseconds(300))
        #expect(outcomes == [.unlocked])
        #expect(cancelledPrompts == 0)
    }
}
