import Foundation
import Testing

@Suite struct NewPasswordTests {
    private let longEnough = String(repeating: "a", count: VaultLimits.minMasterPasswordLength)

    @Test func acceptsALongEnoughMatchingPair() {
        let entry = NewPassword(password: longEnough, confirmation: longEnough)
        #expect(entry.isValid)
        #expect(entry.problem == nil)
        #expect(!entry.isMismatched)
    }

    @Test func rejectsAShortPasswordBeforeCheckingTheConfirmation() {
        let entry = NewPassword(password: String(longEnough.dropLast()), confirmation: "different")
        #expect(entry.problem == VaultLimits.minMasterPasswordMessage)
    }

    @Test func rejectsADifferentConfirmation() {
        let entry = NewPassword(password: longEnough, confirmation: longEnough + "x")
        #expect(!entry.isValid)
        #expect(entry.isMismatched)
    }

    @Test func anEmptyConfirmationIsInvalidButNotYetShownAsAMismatch() {
        let entry = NewPassword(password: longEnough, confirmation: "")
        #expect(!entry.isValid)
        #expect(!entry.isMismatched)
    }
}
