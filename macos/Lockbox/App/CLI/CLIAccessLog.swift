import Foundation

@MainActor
final class CLIAccessLog {
    struct Entry: Equatable {
        let date: Date
        let command: String
        let title: String
        let reason: String?
    }

    private static let limit = 10

    private(set) var entries: [Entry] = []

    nonisolated init() {}

    func record(_ command: CLICommand, titles: [String], reason: String?, at date: Date = Date()) {
        let titles = command == .list ? [String(localized: "every title")] : titles
        let calls = titles.map { Entry(date: date, command: command.rawValue, title: $0, reason: reason) }
        entries = Array((calls + entries).prefix(Self.limit))
    }

    func clear() {
        entries.removeAll()
    }
}
