import Foundation
import Testing

struct CLIRequestSummaryTests {
    private func summary(_ body: [String: Any], from requester: String = "lockbox") throws -> CLIRequestSummary {
        var wire = body
        wire["cmd"] = (body["cmd"] as? String ?? "") + CLICommand.protocolSuffix
        return try CLIRequest(JSONSerialization.data(withJSONObject: wire)).summary(requester: requester)
    }

    private func action(_ body: [String: Any]) throws -> String {
        try summary(body).action
    }

    @Test func eachCommandSaysWhatItWants() throws {
        #expect(try action(["cmd": "list"]) == "lockbox wants to list your secret names")
        #expect(try action(["cmd": "get", "query": "Stripe"]) == "lockbox wants to read “Stripe”")
        #expect(try action(["cmd": "fields", "query": "Stripe"]) == "lockbox wants to see the field names of “Stripe”")
        #expect(try action(["cmd": "totp", "query": "GitHub"]) == "lockbox wants a one-time code from “GitHub”")
        #expect(try action(["cmd": "create", "title": "New"]) == "lockbox wants to create “New”")
        #expect(try action(["cmd": "set", "query": "Stripe", "field": "key", "value": "x"])
            == "lockbox wants to change “Stripe”")
        #expect(try action(["cmd": "trash", "query": "Old"]) == "lockbox wants to move “Old” to the trash")
    }

    @Test func runNamesTheProgramAndWhereTheSecretsComeFrom() throws {
        #expect(try action(["cmd": "run", "query": "Stripe", "program": "npm"])
            == "lockbox wants to run `npm` with secrets from “Stripe”")
        #expect(try action(["cmd": "run", "query": "Stripe"]) == "lockbox wants to run a command with secrets from “Stripe”")
        let references = (1...3).map { ["name": "K\($0)", "title": "Stripe", "field": "f\($0)"] }
        let project: [String: Any] = [
            "cmd": "run", "program": "make", "project": "/Users/me/app/.lockbox", "references": references,
        ]
        #expect(try action(project) == "lockbox wants to run `make` with secrets from .lockbox (3 lines)")
    }

    @Test func theEnvironmentAndSpaceFollowTheAction() throws {
        #expect(try action(["cmd": "get", "query": "Stripe", "environment": "prod"])
            == "lockbox wants to read “Stripe” (prod)")
        #expect(try action(["cmd": "get", "query": "Stripe", "environment": "prod", "space": "Work"])
            == "lockbox wants to read “Stripe” (prod, Work)")
    }

    @Test func callerTextIsOneShortLineWithoutControlCharacters() throws {
        #expect(try action(["cmd": "get", "query": "Str\u{1b}[31mipe\nnow\u{202e}"])
            == "lockbox wants to read “Str[31mipe now”")
        #expect(try summary(["cmd": "list"], from: "evil\ttool").action == "evil tool wants to list your secret names")
        let long = String(repeating: "a", count: 100)
        let shown = CLIText.shown(long)
        #expect(shown.count == 60)
        #expect(shown.hasSuffix("…"))
        #expect(CLIText.shown("  \n ") == "")
    }

    @Test func aReasonIsShownCleanedAndAnEmptyOneIsDropped() throws {
        #expect(try summary(["cmd": "list", "reason": "Deploy\nthe API"]).reason == "Deploy the API")
        #expect(try summary(["cmd": "list", "reason": " "]).reason == nil)
        #expect(try summary(["cmd": "list"]).reason == nil)
        #expect(CLIRequestSummary.reasonLine("deploy") == "Reason given: “deploy”")
    }

    @Test func aReasonMustBeTextWithinTheLimit() throws {
        let limit = String(repeating: "r", count: CLIRequestSummary.reasonLimit)
        #expect(try summary(["cmd": "get", "query": "x", "reason": limit]).reason?.count == 60)
        #expect(throws: CLIFailure.self) { try summary(["cmd": "get", "query": "x", "reason": limit + "r"]) }
        #expect(throws: CLIFailure.self) { try summary(["cmd": "get", "query": "x", "reason": 7]) }
        #expect(throws: CLIFailure.self) { try summary(["cmd": "run", "query": "x", "program": ["npm"]]) }
    }

    @Test func requestsWithAReasonKeepTheCurrentProtocol() throws {
        let request = try CLIRequest(Data(#"{"cmd":"get-v2","query":"x","reason":"deploy"}"#.utf8))
        #expect(request.command == .get)
        #expect(request.string("reason") == "deploy")
    }

    @MainActor @Test func severalWaitingRequestsShowTheFirstAndHowManyMore() {
        let pending = CLIPendingRequests()
        #expect(pending.others == nil)
        pending.add(CLIRequestSummary(action: "first", reason: nil))
        #expect(pending.others == nil)
        pending.add(CLIRequestSummary(action: "second", reason: nil))
        #expect(pending.others?.hasPrefix("and 1 more request") == true)
        pending.add(CLIRequestSummary(action: "third", reason: nil))
        #expect(pending.first?.action == "first")
        #expect(pending.others == "and 2 more requests")
        pending.clear()
        #expect(pending.first == nil)
    }
}
