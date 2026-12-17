import Foundation
import Testing

@MainActor
final class CLIUnlockWaitTests {
    private var prompts: [CLIPendingRequests] = []
    private var cancelledPrompts = 0
    private var dismissPrompt: () -> Void = {}
    private var outcomes: [CLIUnlockWait.Outcome] = []

    private func makeWait(timeout: TimeInterval = 60, cooldown: TimeInterval = 0) -> CLIUnlockWait {
        CLIUnlockWait(timeout: timeout, cooldown: cooldown, prompt: CLIUnlockWait.Prompt(
            present: { [self] requests, onDismiss in
                prompts.append(requests)
                dismissPrompt = onDismiss
            },
            cancel: { [self] in cancelledPrompts += 1 }
        ))
    }

    private func request(_ wait: CLIUnlockWait, wanting action: String = "lockbox wants to list your secret names") {
        wait.wait(for: CLIRequestSummary(action: action, reason: nil)) { [self] in outcomes.append($0) }
    }

    @Test func concurrentRequestsShareOnePromptAndOneUnlock() {
        let wait = makeWait()
        request(wait)
        request(wait)
        request(wait)
        #expect(prompts.count == 1)
        #expect(outcomes.isEmpty)

        wait.unlocked()
        #expect(outcomes == [.unlocked, .unlocked, .unlocked])
    }

    @Test func thePromptShowsTheFirstRequestAndCountsTheRest() {
        let wait = makeWait()
        request(wait, wanting: "lockbox wants to read “Stripe”")
        request(wait, wanting: "other-tool wants to read “GitHub”")
        request(wait, wanting: "other-tool wants to read “AWS”")
        #expect(prompts.count == 1)
        #expect(prompts.first?.first?.action == "lockbox wants to read “Stripe”")
        #expect(prompts.first?.others == "and 2 more requests")

        wait.unlocked()
        #expect(prompts.first?.summaries.isEmpty == true)
    }

    private func requestFrom(_ wait: CLIUnlockWait, caller: String) {
        var summary = CLIRequestSummary(action: "\(caller) wants to list your secret names", reason: nil)
        summary.caller = caller
        wait.wait(for: summary) { [self] in outcomes.append($0) }
    }

    private func unlock(_ wait: CLIUnlockWait) -> [String] {
        var approved: [String] = []
        wait.unlocked { approved.append($0) }
        return approved
    }

    @Test func onlyAnUnlockStartedInThePromptApprovesTheCallerItNames() {
        let wait = makeWait()
        requestFrom(wait, caller: "/bin/first")
        #expect(unlock(wait).isEmpty)

        requestFrom(wait, caller: "/bin/first")
        requestFrom(wait, caller: "/bin/second")
        prompts.last?.noteAuthenticationStarted()
        #expect(unlock(wait) == ["/bin/first"])

        requestFrom(wait, caller: "/bin/first")
        prompts.last?.noteAuthenticationStarted()
        prompts.last?.noteAuthenticationFailed()
        #expect(unlock(wait).isEmpty)
    }

    private func keepsUnlocked(_ wait: CLIUnlockWait) -> Bool {
        var kept = false
        wait.unlocked(keepingUnlocked: { kept = true })
        return kept
    }

    @Test func onlyAnUnlockInThePromptWithTheBoxTickedKeepsTheVaultUnlocked() {
        let wait = makeWait()
        requestFrom(wait, caller: "/bin/agent")
        prompts.last?.keepsUnlocked = true
        #expect(!keepsUnlocked(wait))

        requestFrom(wait, caller: "/bin/agent")
        prompts.last?.noteAuthenticationStarted()
        #expect(!keepsUnlocked(wait))

        requestFrom(wait, caller: "/bin/agent")
        prompts.last?.keepsUnlocked = true
        prompts.last?.noteAuthenticationStarted()
        prompts.last?.noteAuthenticationFailed()
        #expect(!keepsUnlocked(wait))

        requestFrom(wait, caller: "/bin/agent")
        prompts.last?.keepsUnlocked = true
        prompts.last?.noteAuthenticationStarted()
        #expect(keepsUnlocked(wait))
    }

    @Test func aTickedBoxDoesNotCarryOverToTheNextPrompt() {
        let wait = makeWait()
        requestFrom(wait, caller: "/bin/agent")
        prompts.last?.keepsUnlocked = true
        dismissPrompt()
        requestFrom(wait, caller: "/bin/agent")
        prompts.last?.noteAuthenticationStarted()
        #expect(prompts.last?.keepsUnlocked == false)
        #expect(!keepsUnlocked(wait))
    }

    @Test func theApprovalIsRecordedBeforeAnyWaitingRequestResumes() {
        let wait = makeWait()
        requestFrom(wait, caller: "/bin/first")
        prompts.last?.noteAuthenticationStarted()
        var outcomesWhenApproved: [CLIUnlockWait.Outcome] = []
        wait.unlocked { _ in outcomesWhenApproved = outcomes }
        #expect(outcomesWhenApproved.isEmpty)
        #expect(outcomes == [.unlocked])
    }

    @Test func authenticatingInAnOldPromptDoesNotCountForANewOne() {
        let wait = makeWait()
        requestFrom(wait, caller: "/bin/first")
        let stale = prompts.last
        dismissPrompt()
        requestFrom(wait, caller: "/bin/second")
        stale?.noteAuthenticationStarted()
        #expect(prompts.count == 2)
        #expect(unlock(wait).isEmpty)
    }

    @Test func pathsWithInvisibleCharactersAreShownEscaped() {
        #expect(CLIText.escaped("/Users/me/bin/lockbox") == "/Users/me/bin/lockbox")
        #expect(CLIText.escaped("/Users/me/bin/lockbox ") == "/Users/me/bin/lockbox\\u{0020}")
        #expect(CLIText.escaped("/Users/me/bin/\u{202E}xobkcol") == "/Users/me/bin/\\u{202E}xobkcol")
        #expect(CLIText.escaped("/Users/my apps/lockbox") == "/Users/my apps/lockbox")
        #expect(CLIText.escaped("/Users/me/bin/lock\u{200B}box") == "/Users/me/bin/lock\\u{200B}box")
        #expect(CLIText.escaped("/Users/me/bin/lock\u{2060}box") == "/Users/me/bin/lock\\u{2060}box")
        #expect(CLIText.escaped("/Users/me/bin/lock\\u{200B}box") == "/Users/me/bin/lock\\u{005C}u{200B}box")
        #expect(CLIText.escaped("/Users/Džemal/bin/lockbox") == "/Users/Džemal/bin/lockbox")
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
        #expect(prompts.count == 2)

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
        #expect(prompts.count == 1)
        #expect(outcomes == [.dismissed, .dismissed, .dismissed])
    }

    @Test func unlockingEndsTheCooldown() {
        let wait = makeWait(cooldown: 30)
        request(wait)
        dismissPrompt()
        wait.unlocked()
        request(wait)
        #expect(prompts.count == 2)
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
        #expect(prompts.count == 1)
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
