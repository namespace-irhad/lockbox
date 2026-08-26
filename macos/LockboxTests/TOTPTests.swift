import Foundation
import Testing

@Suite struct TOTPTests {
    /// RFC 6238 Appendix B secret ("12345678901234567890" in ASCII).
    private let rfcSecret = Data("12345678901234567890".utf8)
    private let rfcBase32 = "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ"

    @Test func rfc6238Sha1Vectors() {
        let config = TOTPConfig(secret: rfcSecret)
        #expect(TOTP.code(config, at: Date(timeIntervalSince1970: 59)) == "287082")
        #expect(TOTP.code(config, at: Date(timeIntervalSince1970: 1_111_111_109)) == "081804")
        #expect(TOTP.code(config, at: Date(timeIntervalSince1970: 1_234_567_890)) == "005924")

        let eightDigits = TOTPConfig(secret: rfcSecret, digits: 8)
        #expect(TOTP.code(eightDigits, at: Date(timeIntervalSince1970: 59)) == "94287082")
    }

    @Test func secondsRemaining() {
        let config = TOTPConfig(secret: rfcSecret)
        #expect(TOTP.secondsRemaining(config, at: Date(timeIntervalSince1970: 0)) == 30)
        #expect(TOTP.secondsRemaining(config, at: Date(timeIntervalSince1970: 29)) == 1)
        #expect(TOTP.secondsRemaining(config, at: Date(timeIntervalSince1970: 30)) == 30)

        let minuteConfig = TOTPConfig(secret: rfcSecret, period: 60)
        #expect(TOTP.secondsRemaining(minuteConfig, at: Date(timeIntervalSince1970: 59)) == 1)
    }

    @Test func base32Decode() {
        #expect(TOTP.base32Decode(rfcBase32) == rfcSecret)
        // Lowercase with separators and padding decodes identically.
        #expect(TOTP.base32Decode("gezd gnbv-gy3t qojq====") == Data("1234567890".utf8))
        #expect(TOTP.base32Decode("1nvalid!") == nil)
        #expect(TOTP.base32Decode("") == nil)
    }

    @Test func configFromNamedField() throws {
        let config = try #require(TOTP.config(for: EditorField(name: "totp", value: rfcBase32, hidden: true)))
        #expect(config.secret == rfcSecret)
        #expect(config.digits == 6)
        #expect(config.period == 30)
        #expect(config.algorithm == .sha1)

        #expect(TOTP.config(for: EditorField(name: "OTP", value: rfcBase32, hidden: true)) != nil)
        #expect(TOTP.config(for: EditorField(name: "2fa", value: rfcBase32, hidden: true)) != nil)
    }

    @Test func configRejectsWrongNamesAndBadSecrets() {
        // Right secret, wrong field name.
        #expect(TOTP.config(for: EditorField(name: "password", value: rfcBase32, hidden: true)) == nil)
        // Too short (< 16 chars).
        #expect(TOTP.config(for: EditorField(name: "totp", value: "GEZDGNBV", hidden: true)) == nil)
        // Not base32.
        #expect(TOTP.config(for: EditorField(name: "totp", value: "definitely not base32!!!", hidden: true)) == nil)
        // Empty.
        #expect(TOTP.config(for: EditorField(name: "totp", value: "  ", hidden: true)) == nil)
    }

    @Test func configFromOtpauthURI() throws {
        let uri = "otpauth://totp/Example:alice?secret=\(rfcBase32)&issuer=Example&digits=8&period=60&algorithm=SHA256"
        // Field name is irrelevant for otpauth URIs.
        let config = try #require(TOTP.config(for: EditorField(name: "anything", value: uri, hidden: true)))
        #expect(config.secret == rfcSecret)
        #expect(config.digits == 8)
        #expect(config.period == 60)
        #expect(config.algorithm == .sha256)
    }

    @Test func configOtpauthURIRejectionsAndClamps() throws {
        // hotp is not supported.
        #expect(TOTP.config(for: EditorField(name: "totp", value: "otpauth://hotp/x?secret=\(rfcBase32)", hidden: true)) == nil)
        // Missing/invalid secret.
        #expect(TOTP.config(for: EditorField(name: "totp", value: "otpauth://totp/x?secret=!!", hidden: true)) == nil)
        // Out-of-range digits and period fall back to defaults.
        let odd = try #require(TOTP.config(for: EditorField(name: "x", value: "otpauth://totp/x?secret=\(rfcBase32)&digits=12&period=0", hidden: true)))
        #expect(odd.digits == 6)
        #expect(odd.period == 30)
    }
}
