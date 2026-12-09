import Foundation
import Testing

@Suite struct PasswordStrengthTests {
    @Test(arguments: [
        ("", "empty"),
        ("abc", "short, one class"),
        ("password1", "short, two classes"),
    ])
    func weak(password: String, reason: String) {
        #expect(PasswordStrength.assess(password) == .weak, "\(reason)")
    }

    @Test(arguments: [
        ("Passw0rd", "short, three classes"),
        ("P@ssw0rd", "short, four classes"),
        ("abcdefghijklmnopqrstuvwxy", "25 characters, one class"),
    ])
    func fair(password: String, reason: String) {
        #expect(PasswordStrength.assess(password) == .fair, "\(reason)")
    }

    @Test(arguments: [
        ("Abcdef0hijklmnop", "16 characters, three classes"),
        ("Abcdefgh0jklmnopqrs", "19 characters, three classes"),
    ])
    func good(password: String, reason: String) {
        #expect(PasswordStrength.assess(password) == .good, "\(reason)")
    }

    @Test(arguments: [
        ("Abcdef0hijklmnopqrs!", "20 characters, four classes"),
        ("Abcdefg0ijklmnopqrstuvwxyzabcdef", "32 characters, three classes"),
    ])
    func strong(password: String, reason: String) {
        #expect(PasswordStrength.assess(password) == .strong, "\(reason)")
    }
}
