import Foundation
import Testing

@Suite struct LibraryNamesTests {
    @Test func namesThatDifferOnlyInCaseAreTheSame() {
        #expect(LibraryNames.same("Work", "work"))
        #expect(LibraryNames.same("ČAJ", "čaj"))
        #expect(!LibraryNames.same("Work", "Works"))
        #expect(LibraryNames.same("Caf\u{e9}", "CAFE\u{301}"))
        #expect(!LibraryNames.same("Cafe", "Caf\u{e9}"))
        #expect(LibraryNames.unique(["Caf\u{e9}", "CAFE\u{301}"]) == ["Caf\u{e9}"])
        #expect(LibraryNames.unique(["Work", "work", "Home", "WORK"]) == ["Work", "Home"])
        #expect(LibraryNames.sorted(["beta", "Alpha", "ALPHA"]) == ["Alpha", "beta"])
    }

    @Test func includingSwapsInTheGivenSpellingOrAppendsIt() {
        #expect(LibraryNames.including("work", in: ["Personal", "Work"]) == ["Personal", "work"])
        #expect(LibraryNames.including("Acme", in: ["Personal", "Work"]) == ["Personal", "Work", "Acme"])
    }

    @Test func manualOrderComesFirstWithoutDuplicates() {
        let folders = ["Ops", "Billing", "API"]
        #expect(LibraryNames.ordered(folders, by: ["ops", "API", "Ops", "Gone"]) == ["Ops", "API", "Billing"])
        #expect(LibraryNames.ordered(folders, by: []) == ["API", "Billing", "Ops"])
    }

    @Test func renamingIntoAnExistingFolderLeavesOneEntry() {
        let order = LibraryNames.renaming("A", to: "B", in: ["B", "A", "C"])
        #expect(order == ["B", "C"])
        #expect(LibraryNames.ordered(["B", "C"], by: order) == ["B", "C"])
        #expect(LibraryNames.renaming("a", to: "Z", in: ["A", "C"]) == ["Z", "C"])
    }

    @Test func uiStateRoundTripsAndToleratesJunk() {
        let state = LibraryUIState(folderOrders: ["work": ["Ops", "API"], "": ["API"]])
        #expect(LibraryUIState(json: state.json) == state)
        #expect(LibraryUIState().json.isEmpty)
        #expect(LibraryUIState(json: "").folderOrders.isEmpty)
        #expect(LibraryUIState(json: "not json").folderOrders.isEmpty)
    }
}
