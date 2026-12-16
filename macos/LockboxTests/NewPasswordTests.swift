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

    @Test func theSameLettersTypedAsDifferentBytesDoNotMatch() {
        let composed = longEnough + "\u{E9}"
        let decomposed = longEnough + "e\u{301}"
        let entry = NewPassword(password: composed, confirmation: decomposed)
        #expect(!entry.matches)
        #expect(entry.isMismatched)
        #expect(!entry.isValid)
    }

    @Test func anEmptyConfirmationIsInvalidButNotYetShownAsAMismatch() {
        let entry = NewPassword(password: longEnough, confirmation: "")
        #expect(!entry.isValid)
        #expect(!entry.isMismatched)
    }
}
