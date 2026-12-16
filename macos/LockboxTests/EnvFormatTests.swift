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

    @Test func settingReplacesTheExactKeyAndKeepsTheRest() throws {
        let text = "# keys\r\nexport TOKEN=old\n\nOTHER=\"a b\"\nHASHED=\"x # y\"\nSINGLE='x'\nEMPTY=\n"
        #expect(try EnvFormat.setting("TOKEN", to: "new value", in: text)
            == "# keys\nexport TOKEN=\"new value\"\n\nOTHER=\"a b\"\nHASHED=\"x # y\"\nSINGLE='x'\nEMPTY=\n")
        let tricky = "say \"hi\" to C:\\dir # now"
        let stored = try EnvFormat.setting("TOKEN", to: tricky, in: "A=1")
        #expect(try #require(EnvFormat.parseStrict(stored)).last?.value == tricky)
        #expect(try EnvFormat.setting("ADDED", to: "x", in: "A=1\n") == "A=1\nADDED=x\n")
        #expect(try EnvFormat.setting("ADDED", to: "x", in: "A=1") == "A=1\nADDED=x")
        #expect(try EnvFormat.setting("TOKEN", to: "x", in: " \n") == "TOKEN=x")
    }

    @Test func readerAndUpdaterSplitLinesTheSameWay() throws {
        let text = "TOKEN=old\rOTHER=keep"
        #expect(try #require(EnvFormat.parseStrict(text)).map(\.name) == ["TOKEN", "OTHER"])
        let updated = try EnvFormat.setting("TOKEN", to: "new", in: text)
        #expect(updated == "TOKEN=new\nOTHER=keep")
        #expect(try #require(EnvFormat.parseStrict(updated)).map(\.value) == ["new", "keep"])
        #expect(try EnvFormat.setting("B", to: "2", in: "A=1\r\nC=3\u{2028}D=4") == "A=1\nC=3\nD=4\nB=2")
    }

    @Test func settingRefusesTextThatIsNotAssignments() {
        for text in [
            "TOKEN=1\nplain words",
            "-----BEGIN KEY-----",
            "bad key=1",
            "OTHER==padding\nTOKEN=old",
            "CONFIG=\"A=1\nTOKEN=inside\"",
            "CONFIG='open\nTOKEN=x",
            "CONFIG=\"ends with escaped quote\\\"\nTOKEN=x",
            "CONFIG=`A=1\nTOKEN=inside`",
            "CONFIG=`single line`\nTOKEN=x",
            "TOKEN=",
            "TOKEN==padding",
            "dGhpc2lzc2VjcmV0dG9rZW4=",
            "CONFIG='one\\'\nTOKEN=inside'",
            "CONFIG=\"a\\\"b\"\nTOKEN=x",
            "CONFIG=it's\nTOKEN=x",
            "CONFIG=C:\\dir\nTOKEN=x",
            "CONFIG=\"a\"b\"\nTOKEN=x",
            "TOKEN=old # rotation instructions",
        ] {
            #expect(throws: EnvFormat.UpdateError.unreadable, "\(text)") {
                try EnvFormat.setting("TOKEN", to: "x", in: text)
            }
        }
    }

    @Test func settingRefusesValuesThatWouldNotReadBackExactly() {
        for value in ["line one\r\nline two", "a\nb", "a\rb", "a\u{2028}b", "a\u{85}b"] {
            for body in ["", "A=1"] {
                #expect(throws: EnvFormat.UpdateError.unsupportedValue) {
                    try EnvFormat.setting("TOKEN", to: value, in: body)
                }
            }
        }
    }

    @Test func settingRefusesAKeyThatIsAssignedTwice() {
        #expect(throws: EnvFormat.UpdateError.duplicateKey) {
            try EnvFormat.setting("TOKEN", to: "x", in: "TOKEN=first\nexport TOKEN=second")
        }
        for (key, text) in [
            ("OTHER", "TOKEN=1\nTOKEN=2"),
            ("OTHER", "TOKEN=1\ntoken=2"),
            ("token", "TOKEN=1\nOTHER=2"),
        ] {
            #expect(throws: EnvFormat.UpdateError.duplicateKey, "\(key) \(text)") {
                try EnvFormat.setting(key, to: "x", in: text)
            }
        }
    }
}
