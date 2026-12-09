import SwiftUI

extension TimeInterval {
    static let day: TimeInterval = 86_400
}

enum Expiry {
    static let warningDays = 14

    static func daysUntil(_ expiresAt: String?) -> Int? {
        guard let expiresAt, let date = DisplayDate.parse(expiresAt) else { return nil }
        return Int((date.timeIntervalSinceNow / .day).rounded(.up))
    }

    static func isSoon(_ expiresAt: String?) -> Bool {
        guard let days = daysUntil(expiresAt) else { return false }
        return days <= warningDays
    }

    static func daysUntilPurge(deletedAt: String) -> Int {
        let retentionDays = VaultLimits.trashRetentionDays
        guard let deleted = DisplayDate.parse(deletedAt) else { return retentionDays }
        let purge = deleted.addingTimeInterval(TimeInterval(retentionDays) * .day)
        return max(0, Int((purge.timeIntervalSinceNow / .day).rounded(.up)))
    }
}

struct ExpiryHint {
    let text: String
    let tint: Color

    init?(expiresAt: String?) {
        guard let days = Expiry.daysUntil(expiresAt), days <= Expiry.warningDays else { return nil }
        if days <= 0 {
            text = String(localized: "Expired")
            tint = Theme.production
        } else {
            text = String(localized: "Expires in \(days) days")
            tint = Theme.staging
        }
    }
}
