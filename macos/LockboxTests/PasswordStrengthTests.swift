import Foundation
import Testing

@Suite struct PasswordStrengthTests {
    @Test func weakInputs() {
        #expect(PasswordStrength.assess("") == .weak)
        #expect(PasswordStrength.assess("abc") == .weak)
        #expect(PasswordStrength.assess("password1") == .weak) // 2 classes, short
    }

    @Test func fairInputs() {
        #expect(PasswordStrength.assess("Passw0rd") == .fair) // 3 classes
        #expect(PasswordStrength.assess("P@ssw0rd") == .fair) // 4 classes, still short
        #expect(PasswordStrength.assess("abcdefghijklmnopqrstuvwxy") == .fair) // 25 chars, 1 class
    }

    @Test func goodInputs() {
        #expect(PasswordStrength.assess("Abcdef0hijklmnop") == .good) // 16 chars, 3 classes
        #expect(PasswordStrength.assess("Abcdefgh0jklmnopqrs") == .good) // 19 chars, 3 classes
    }

    @Test func strongInputs() {
        #expect(PasswordStrength.assess("Abcdef0hijklmnopqrs!") == .strong) // 20 chars, 4 classes
        #expect(PasswordStrength.assess("Abcdefg0ijklmnopqrstuvwxyzabcdef") == .strong) // 32 chars, 3 classes
    }
}

/// generatePassword comes from the Rust FFI dylib linked into this bundle.
@Suite struct GeneratePasswordTests {
    @Test func lengthIsClampedTo8Through128() {
        #expect(generatePassword(length: 1, upper: false, digits: false, symbols: false).count == 8)
        #expect(generatePassword(length: 500, upper: false, digits: false, symbols: false).count == 128)
        #expect(generatePassword(length: 24, upper: true, digits: true, symbols: true).count == 24)
    }

    @Test func requestedClassesAreAllPresent() {
        let password = generatePassword(length: 32, upper: true, digits: true, symbols: true)
        #expect(password.contains(where: { $0.isLowercase }))
        #expect(password.contains(where: { $0.isUppercase }))
        #expect(password.contains(where: { $0.isNumber }))
        #expect(password.contains(where: { !$0.isLetter && !$0.isNumber }))

        let lowerOnly = generatePassword(length: 32, upper: false, digits: false, symbols: false)
        #expect(lowerOnly.allSatisfy { $0.isLowercase })
    }
}
