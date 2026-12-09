import Foundation
import Testing

@MainActor
struct CLIAccessLogTests {
    private let log = CLIAccessLog()
    private let start = Date(timeIntervalSince1970: 1_000_000)

    @Test func newestCallComesFirst() {
        log.record(.get, titles: ["GitHub"], at: start)
        log.record(.run, titles: ["Stripe", "Postgres"], at: start.addingTimeInterval(60))
        #expect(log.entries == [
            CLIAccessLog.Entry(date: start.addingTimeInterval(60), command: "run", title: "Stripe"),
            CLIAccessLog.Entry(date: start.addingTimeInterval(60), command: "run", title: "Postgres"),
            CLIAccessLog.Entry(date: start, command: "get", title: "GitHub"),
        ])
    }

    @Test func listingIsOneEntryThatNamesNoSecret() {
        log.record(.list, titles: [], at: start)
        #expect(log.entries == [CLIAccessLog.Entry(date: start, command: "list", title: "every title")])
    }

    @Test func changesAreRecordedWithTheirTitle() {
        log.record(.create, titles: ["Stripe"], at: start)
        log.record(.set, titles: ["Stripe"], at: start)
        log.record(.trash, titles: ["Stripe"], at: start)
        #expect(log.entries.map(\.command) == ["trash", "set", "create"])
        #expect(log.entries.map(\.title) == ["Stripe", "Stripe", "Stripe"])
    }

    @Test func onlyTheLastTenCallsAreKept() {
        for index in 1...12 {
            log.record(.totp, titles: ["secret \(index)"], at: start)
        }
        #expect(log.entries.count == 10)
        #expect(log.entries.first?.title == "secret 12")
        #expect(log.entries.last?.title == "secret 3")
    }

    @Test func clearingForgetsEverything() {
        log.record(.get, titles: ["GitHub"])
        log.clear()
        #expect(log.entries.isEmpty)
    }
}
