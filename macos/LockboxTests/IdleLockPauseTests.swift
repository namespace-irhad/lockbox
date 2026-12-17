import Foundation
import Testing

struct IdleLockPauseTests {
    private let start = Date(timeIntervalSinceReferenceDate: 0)

    @Test func nothingHoldsTheIdleLockUntilAPauseStarts() {
        #expect(!IdleLockPause().holds(at: start))
    }

    @Test func aPauseHoldsTheIdleLockForTenMinutes() {
        var pause = IdleLockPause()
        pause.start(at: start)
        #expect(pause.holds(at: start.addingTimeInterval(9 * 60 + 59)))
        #expect(!pause.holds(at: start.addingTimeInterval(10 * 60)))
    }

    @Test func lockingEndsThePause() {
        var pause = IdleLockPause()
        pause.start(at: start)
        pause.end()
        #expect(!pause.holds(at: start.addingTimeInterval(60)))
    }
}
