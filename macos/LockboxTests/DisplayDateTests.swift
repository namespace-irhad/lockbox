import Foundation
import Testing

@Suite struct DisplayDateTests {
    @Test func parsesRFC3339WithoutFraction() {
        let input = "2024-03-01T12:30:45Z"
        let output = DisplayDate.format(input)
        #expect(output != input)
        #expect(!output.contains("T"))
    }

    @Test func parsesRFC3339WithFraction() {
        let input = "2024-03-01T12:30:45.123Z"
        let output = DisplayDate.format(input)
        #expect(output != input)
        // Same instant with and without a zero fraction renders identically.
        #expect(DisplayDate.format("2024-03-01T12:30:45.000Z") == DisplayDate.format("2024-03-01T12:30:45Z"))
    }

    @Test func garbagePassesThroughUnchanged() {
        #expect(DisplayDate.format("not a date") == "not a date")
        #expect(DisplayDate.format("") == "")
        #expect(DisplayDate.format("2024-03-01") == "2024-03-01")
    }
}
