import Foundation
import Testing

@Suite struct ExpiryTests {
    private func timestamp(daysFromNow days: Double) -> String {
        DisplayDate.iso8601(Date().addingTimeInterval(days * .day))
    }

    @Test func secretsWithoutAnExpiryNeverExpire() {
        #expect(Expiry.daysUntil(nil) == nil)
        #expect(!Expiry.isSoon(nil))
        #expect(ExpiryHint(expiresAt: nil) == nil)
    }

    @Test func expiryInsideTheWarningWindowIsSoon() {
        let insideWindow = timestamp(daysFromNow: Double(Expiry.warningDays) - 0.5)
        #expect(Expiry.isSoon(insideWindow))
        #expect(ExpiryHint(expiresAt: insideWindow) != nil)
    }

    @Test func expiryBeyondTheWarningWindowIsNotSoon() {
        let beyondWindow = timestamp(daysFromNow: Double(Expiry.warningDays) + 2)
        #expect(!Expiry.isSoon(beyondWindow))
        #expect(ExpiryHint(expiresAt: beyondWindow) == nil)
    }

    @Test func pastExpiryReadsAsExpired() {
        let hint = ExpiryHint(expiresAt: timestamp(daysFromNow: -3))
        #expect(hint?.text == String(localized: "Expired"))
    }

    @Test func trashCountsDownFromTheRetentionPeriod() {
        #expect(Expiry.daysUntilPurge(deletedAt: timestamp(daysFromNow: 0)) == VaultLimits.trashRetentionDays)
        #expect(Expiry.daysUntilPurge(deletedAt: timestamp(daysFromNow: -1.5)) == VaultLimits.trashRetentionDays - 1)
        #expect(Expiry.daysUntilPurge(deletedAt: timestamp(daysFromNow: -400)) == 0)
    }

    @Test func unreadableDeletionDateKeepsTheFullRetention() {
        #expect(Expiry.daysUntilPurge(deletedAt: "") == VaultLimits.trashRetentionDays)
    }
}
