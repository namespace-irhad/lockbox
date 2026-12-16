import Foundation
import Testing

@Suite struct TOTPTests {
    private let rfc6238Secret = Data("12345678901234567890".utf8)
    private let rfc6238Base32 = "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ"

    private func fieldConfig(name: String, value: String) -> TOTPConfig? {
        EditorField(name: name, value: value, hidden: true).totpConfig
    }

    @Test func rfc6238Sha1Vectors() {
        let config = TOTPConfig(secret: rfc6238Secret)
        #expect(TOTP.code(config, at: Date(timeIntervalSince1970: 59)) == "287082")
        #expect(TOTP.code(config, at: Date(timeIntervalSince1970: 1_111_111_109)) == "081804")
        #expect(TOTP.code(config, at: Date(timeIntervalSince1970: 1_234_567_890)) == "005924")

        let eightDigits = TOTPConfig(secret: rfc6238Secret, digits: 8)
        #expect(TOTP.code(eightDigits, at: Date(timeIntervalSince1970: 59)) == "94287082")
    }

    @Test func rfc6238Sha256AndSha512Vectors() {
        let sha256 = TOTPConfig(secret: Data("12345678901234567890123456789012".utf8), digits: 8, algorithm: .sha256)
        let sha512 = TOTPConfig(
            secret: Data("1234567890123456789012345678901234567890123456789012345678901234".utf8),
            digits: 8,
            algorithm: .sha512
        )
        let vectors: [(TimeInterval, String, String)] = [
            (59, "46119246", "90693936"),
            (1_111_111_109, "68084774", "25091201"),
            (1_234_567_890, "91819424", "93441116"),
            (20_000_000_000, "77737706", "47863826"),
        ]
        for (seconds, expected256, expected512) in vectors {
            let date = Date(timeIntervalSince1970: seconds)
            #expect(TOTP.code(sha256, at: date) == expected256)
            #expect(TOTP.code(sha512, at: date) == expected512)
        }
    }

    @Test func copyingTakesTheNextCodeOnlyInTheLastFourSeconds() {
        let config = TOTPConfig(secret: rfc6238Secret)
        let fiveLeft = Date(timeIntervalSince1970: 55)
        let fourLeft = Date(timeIntervalSince1970: 56)
        let current = TOTP.codeToCopy(config, at: fiveLeft)
        #expect(current.isNext == false)
        #expect(current.code == TOTP.code(config, at: fiveLeft))
        let next = TOTP.codeToCopy(config, at: fourLeft)
        #expect(next.isNext == true)
        #expect(next.code == TOTP.code(config, at: Date(timeIntervalSince1970: 60)))
    }

    @Test func countdownRestartsEveryPeriod() {
        let config = TOTPConfig(secret: rfc6238Secret)
        #expect(TOTP.secondsRemaining(config, at: Date(timeIntervalSince1970: 0)) == 30)
        #expect(TOTP.secondsRemaining(config, at: Date(timeIntervalSince1970: 29)) == 1)
        #expect(TOTP.secondsRemaining(config, at: Date(timeIntervalSince1970: 30)) == 30)

        let minuteConfig = TOTPConfig(secret: rfc6238Secret, period: 60)
        #expect(TOTP.secondsRemaining(minuteConfig, at: Date(timeIntervalSince1970: 59)) == 1)
    }

    @Test func base32IgnoresCaseSeparatorsAndPadding() {
        #expect(TOTP.base32Decode(rfc6238Base32) == rfc6238Secret)
        #expect(
            TOTP.base32Decode("gezd gnbv-gy3t qojq====") == Data("1234567890".utf8),
            "lowercase, separators and padding are ignored"
        )
        #expect(TOTP.base32Decode("1nvalid!") == nil)
        #expect(TOTP.base32Decode("") == nil)
    }

    @Test func configFromNamedField() throws {
        let config = try #require(fieldConfig(name: "totp", value: rfc6238Base32))
        #expect(config.secret == rfc6238Secret)
        #expect(config.digits == 6)
        #expect(config.period == 30)
        #expect(config.algorithm == .sha1)
    }

    @Test(arguments: ["totp", "OTP", "2fa", " Totp "])
    func recognisedFieldNames(name: String) {
        #expect(fieldConfig(name: name, value: rfc6238Base32) != nil)
    }

    @Test func configRejectsWrongNamesAndBadSecrets() {
        #expect(fieldConfig(name: "password", value: rfc6238Base32) == nil, "valid secret, unrelated field name")
        #expect(fieldConfig(name: "totp", value: "GEZDGNBV") == nil, "shorter than 16 characters")
        #expect(fieldConfig(name: "totp", value: "definitely not base32!!!") == nil, "not base32")
        #expect(fieldConfig(name: "totp", value: "  ") == nil, "blank")
    }

    @Test func otpauthURIWorksUnderAnyFieldName() throws {
        let uri = "otpauth://totp/Example:alice?secret=\(rfc6238Base32)&issuer=Example&digits=8&period=60&algorithm=SHA256"
        let config = try #require(fieldConfig(name: "anything", value: uri))
        #expect(config.secret == rfc6238Secret)
        #expect(config.digits == 8)
        #expect(config.period == 60)
        #expect(config.algorithm == .sha256)
    }

    @Test func otpauthURIRejectsHOTPAndBadSecrets() {
        #expect(fieldConfig(name: "totp", value: "otpauth://hotp/x?secret=\(rfc6238Base32)") == nil)
        #expect(fieldConfig(name: "totp", value: "otpauth://totp/x?secret=!!") == nil)
        #expect(fieldConfig(name: "totp", value: "otpauth://totp/x") == nil)
    }

    @Test func otpauthURIFallsBackToDefaultsForOutOfRangeValues() throws {
        let uri = "otpauth://totp/x?secret=\(rfc6238Base32)&digits=12&period=0"
        let config = try #require(fieldConfig(name: "x", value: uri))
        #expect(config.digits == 6)
        #expect(config.period == 30)
    }
}
