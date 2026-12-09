import Foundation
import Testing

@Suite struct EnvFormatTests {
    @Test func multiFieldRoundTripPreservesTrickyValues() throws {
        let fields = [
            EditorField(name: "API_KEY", value: "abc123", hidden: true),
            EditorField(name: "NOTE", value: "line1\nline2", hidden: true),
            EditorField(name: "QUOTED", value: "he said \"hi\"", hidden: true),
            EditorField(name: "WINPATH", value: "C:\\dir\\file", hidden: true),
        ]
        let encoded = EnvFormat.encode(fields)
        let decoded = try #require(EnvFormat.parseStrict(encoded))
        #expect(decoded.map(\.name) == fields.map(\.name))
        #expect(decoded.map(\.value) == fields.map(\.value))
    }

    @Test func escapeQuotesValuesWithSpacesAndHashes() {
        #expect(EnvFormat.escapeValue("plain") == "plain")
        #expect(EnvFormat.escapeValue("a b") == "\"a b\"")
        #expect(EnvFormat.escapeValue("a#b") == "\"a#b\"")
        #expect(EnvFormat.escapeValue("a\nb") == "\"a\\nb\"")
        #expect(EnvFormat.escapeValue("=abc") == "\"=abc\"")
        #expect(EnvFormat.escapeValue("abc\t") == "\"abc\t\"")
        #expect(EnvFormat.escapeValue("\u{A0}abc") == "\"\u{A0}abc\"")
        #expect(EnvFormat.escapeValue("a\rb") == "\"a\\rb\"")
        #expect(EnvFormat.escapeValue("a\r\nb") == "\"a\\nb\"")
    }

    @Test func parseHandlesExportPrefixAndQuoting() throws {
        let decoded = try #require(EnvFormat.parseStrict("""
        export FOO=bar
        SINGLE='keep me'
        DOUBLE="tab\\\\slash"
        """))
        #expect(decoded.count == 3)
        #expect(decoded[0].name == "FOO" && decoded[0].value == "bar")
        #expect(decoded[1].value == "keep me")
        #expect(decoded[2].value == "tab\\slash")
    }

    @Test func parseSkipsComments() throws {
        let decoded = try #require(EnvFormat.parseStrict("""
        # comment line
        FOO=1

        BAR=2
        """))
        #expect(decoded.map(\.name) == ["FOO", "BAR"])
    }

    @Test func oneUnparseableLineRejectsTheWholeText() {
        #expect(EnvFormat.parseStrict("""
        FOO=1
        9BAD=2
        no equals here
        """) == nil)
    }

    @Test func base64WithPaddingIsNotAnAssignment() {
        #expect(EnvFormat.parseStrict("dGVzdA==") == nil)
        #expect(EnvFormat.parseStrict("dGVzdGluZw=") == nil)
    }

    @Test func emptyAssignmentAmongOthersIsKept() throws {
        let decoded = try #require(EnvFormat.parseStrict("FOO=\nBAR=1"))
        #expect(decoded.map(\.value) == ["", "1"])
    }

    @Test func parseReturnsNilWhenNothingUsable() {
        #expect(EnvFormat.parseStrict("") == nil)
        #expect(EnvFormat.parseStrict("   \n# just a comment\n") == nil)
    }

    @Test func singleFieldEncoding() {
        let multiline = [EditorField(name: "content", value: "line1\nline2", hidden: true)]
        #expect(EnvFormat.encode(multiline) == "line1\nline2")

        let nameless = [EditorField(name: "  ", value: "raw body", hidden: true)]
        #expect(EnvFormat.encode(nameless) == "raw body")

        let simple = [EditorField(name: "token", value: "abc", hidden: true)]
        #expect(EnvFormat.encode(simple) == "TOKEN=abc")

        #expect(EnvFormat.encode([]) == "")
    }

    @Test func keysAreSanitizedIntoVariableNames() {
        #expect(EnvFormat.sanitizeKey("my key!") == "MY_KEY_")
        #expect(EnvFormat.sanitizeKey("9lives") == "_9LIVES")
        #expect(EnvFormat.sanitizeKey("a--b") == "A_B")
        #expect(EnvFormat.sanitizeKey("") == "_")
        #expect(EnvFormat.sanitizeKey("already_OK_2") == "ALREADY_OK_2")
    }

    @Test func validKeysAreIdentifiers() {
        #expect(EnvFormat.isValidKey("_private"))
        #expect(EnvFormat.isValidKey("Api_Key2"))
        #expect(!EnvFormat.isValidKey("2fa"))
        #expect(!EnvFormat.isValidKey("with space"))
        #expect(!EnvFormat.isValidKey(""))
    }
}
