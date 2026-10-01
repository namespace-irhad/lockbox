import Foundation

enum DisplayDate {
    private static let isoWithFraction: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    private static let iso: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()
    private static let output: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    static func format(_ rfc3339: String) -> String {
        guard let date = parse(rfc3339) else {
            return rfc3339
        }
        return output.string(from: date)
    }

    static func parse(_ rfc3339: String) -> Date? {
        isoWithFraction.date(from: rfc3339) ?? iso.date(from: rfc3339)
    }

    static func iso8601(_ date: Date) -> String {
        iso.string(from: date)
    }

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter
    }()

    static func relative(_ rfc3339: String) -> String {
        guard let date = parse(rfc3339) else { return rfc3339 }
        if Date().timeIntervalSince(date) < 60 {
            return String(localized: "Just now")
        }
        return relativeFormatter.localizedString(for: date, relativeTo: Date())
    }

    static func daysUntilPurge(deletedAt: String, retentionDays: Int = VaultLimits.trashRetentionDays) -> Int {
        guard let deleted = parse(deletedAt) else { return retentionDays }
        let expiry = deleted.addingTimeInterval(TimeInterval(retentionDays) * .day)
        let remaining = expiry.timeIntervalSinceNow / .day
        return max(0, Int(remaining.rounded(.up)))
    }
}
