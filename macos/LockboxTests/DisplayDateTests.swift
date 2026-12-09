import Foundation
import Testing

@Suite struct DisplayDateTests {
    @Test func parsesRFC3339WithoutFraction() {
        #expect(DisplayDate.parse("2024-03-01T12:30:45Z") == Date(timeIntervalSince1970: 1_709_296_245))
    }

    @Test func parsesRFC3339WithFraction() {
        #expect(DisplayDate.parse("2024-03-01T12:30:45.500Z") == Date(timeIntervalSince1970: 1_709_296_245.5))
    }

    @Test func relativeTimeIsJustNowWithinTheFirstMinute() {
        let justNow = DisplayDate.relative(DisplayDate.iso8601(Date().addingTimeInterval(-5)))
        let anHourAgo = DisplayDate.relative(DisplayDate.iso8601(Date().addingTimeInterval(-3600)))
        #expect(justNow == String(localized: "Just now"))
        #expect(anHourAgo != justNow)
        #expect(DisplayDate.relative("not a date") == "not a date")
    }

    @Test func zeroFractionRendersLikeNoFraction() {
        #expect(DisplayDate.format("2024-03-01T12:30:45.000Z") == DisplayDate.format("2024-03-01T12:30:45Z"))
    }

    @Test func parsesTimestampsAsTheVaultWritesThem() {
        let withOffset = DisplayDate.parse("2026-12-09T10:00:00.123456789+00:00")
        #expect(withOffset != nil)
        #expect(DisplayDate.parse("2026-12-09T10:00:00+00:00") == DisplayDate.parse("2026-12-09T10:00:00Z"))
    }

    @Test func garbagePassesThroughUnchanged() {
        #expect(DisplayDate.format("not a date") == "not a date")
        #expect(DisplayDate.format("") == "")
        #expect(DisplayDate.format("2024-03-01") == "2024-03-01")
    }
}
