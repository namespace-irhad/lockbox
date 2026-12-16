import Foundation
import Testing

@Suite struct SecretMaskTests {
    @Test func lineNeverRevealsTheRealLength() {
        #expect(SecretMask.line("abc") == String(repeating: "•", count: 6))
        #expect(SecretMask.line("abcdefghij") == String(repeating: "•", count: 10))
        #expect(SecretMask.line(String(repeating: "x", count: 200)) == String(repeating: "•", count: 28))
    }

    @Test func blankLinesStayBlank() {
        #expect(SecretMask.line("") == "")
        #expect(SecretMask.line("   ") == "")
    }

    @Test func envLineKeepsTheNameAndMasksTheValue() {
        #expect(SecretMask.maskingValue(ofEnvLine: "API_KEY=abcdefgh") == "API_KEY=" + SecretMask.line("abcdefgh"))
    }

    @Test func envLineWithoutAValidNameIsMaskedWhole() {
        #expect(SecretMask.maskingValue(ofEnvLine: "# comment") == SecretMask.line("# comment"))
        #expect(SecretMask.maskingValue(ofEnvLine: "9BAD=value") == SecretMask.line("9BAD=value"))
    }

    @Test func paddedBase64LinesAreMaskedWhole() {
        #expect(SecretMask.maskingValue(ofEnvLine: "dGhpc2lzc2VjcmV0dG9rZW4=") == SecretMask.line("dGhpc2lzc2VjcmV0dG9rZW4="))
        #expect(SecretMask.maskingValue(ofEnvLine: "dGhpc2lzc2VjcmV0dG9rZW4h==") == SecretMask.line("dGhpc2lzc2VjcmV0dG9rZW4h=="))
    }
}
