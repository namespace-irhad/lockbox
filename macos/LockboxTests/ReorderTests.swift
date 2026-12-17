import Foundation
import Testing

@Suite struct ReorderTests {
    private let grouped: [ReorderRow] = [
        .header("Acme"),
        .item("a1", group: "Acme"),
        .item("a2", group: "Acme"),
        .header("Infra"),
        .item("i1", group: "Infra"),
    ]
    private let groupedHeights: [CGFloat] = [20, 40, 40, 20, 40]

    private func target(_ index: Int, by translation: CGFloat) -> ReorderTarget? {
        Reorder.target(moving: index, by: translation, in: grouped, heights: groupedHeights, spacing: 0)
    }

    private func drop(_ index: Int, by translation: CGFloat) -> ReorderDrop? {
        target(index, by: translation).flatMap { Reorder.drop(moving: index, to: $0, in: grouped) }
    }

    @Test func theDropIndexFollowsTheDraggedRowsCenter() {
        let heights: [CGFloat] = [30, 50, 30, 30]
        let drop = { (index: Int, translation: CGFloat) in
            Reorder.dropIndex(moving: index, by: translation, heights: heights, spacing: 10)
        }
        #expect(drop(0, 0) == 0)
        #expect(drop(0, 20) == 0)
        #expect(drop(0, 40) == 0)
        #expect(drop(0, 60) == 1)
        #expect(drop(0, 1000) == 3)
        #expect(drop(3, -1000) == 0)
        #expect(drop(2, -40) == 2)
        #expect(drop(2, -60) == 1)
        #expect(drop(2, -20) == 2)
        #expect(drop(1, 0) == 1)
        #expect(drop(9, 50) == 9)
    }

    @Test func rowsBetweenTheOldAndNewPlaceSlideByTheGap() {
        #expect(Reorder.offset(of: 1, moving: 0, to: 2, gap: 30) == -30)
        #expect(Reorder.offset(of: 2, moving: 0, to: 2, gap: 30) == -30)
        #expect(Reorder.offset(of: 3, moving: 0, to: 2, gap: 30) == 0)
        #expect(Reorder.offset(of: 1, moving: 3, to: 1, gap: 30) == 30)
        #expect(Reorder.offset(of: 2, moving: 3, to: 1, gap: 30) == 30)
        #expect(Reorder.offset(of: 0, moving: 3, to: 1, gap: 30) == 0)
        #expect(Reorder.offset(of: 1, moving: 1, to: 1, gap: 30) == 0)
    }

    @Test func aRowDraggedWithinItsGroupLandsBesideItsNeighbour() {
        #expect(target(1, by: 0) == .slot(1))
        #expect(drop(1, by: 0) == nil)
        #expect(drop(1, by: 15) == nil)
        #expect(target(1, by: 50) == .slot(2))
        #expect(drop(1, by: 50) == .beside("a2", after: true))
        #expect(drop(2, by: -50) == .beside("a1", after: false))
    }

    @Test func aRowOverAnotherFoldersHeaderGoesIntoThatFolder() {
        #expect(target(1, by: 61) == .into("Infra"))
        #expect(drop(1, by: 61) == .into("Infra"))
        #expect(target(2, by: 30) == .into("Infra"))
    }

    @Test func aRowPastAnotherFoldersHeaderLandsInThatGroup() {
        #expect(target(1, by: 90) == .slot(3))
        #expect(drop(1, by: 90) == .beside("i1", after: false))
        #expect(drop(1, by: 200) == .beside("i1", after: true))
    }

    @Test func aRowDraggedOverItsOwnHeaderMovesToTheGroupAbove() {
        #expect(target(4, by: -40) == .slot(3))
        #expect(drop(4, by: -40) == .beside("a2", after: true))
        #expect(drop(4, by: -60) == .beside("a1", after: true))
    }

    @Test func nothingLandsAboveTheFirstHeader() {
        #expect(target(1, by: -40) == .slot(1))
        #expect(drop(1, by: -40) == nil)
        #expect(drop(4, by: -1000) == .beside("a1", after: false))
    }

    @Test func aGroupWithNoOtherRowsTakesTheRowIntoItsFolder() {
        let rows: [ReorderRow] = [.header("Acme"), .item("a1", group: "Acme"), .header("Infra"), .header("Web"), .fixed]
        #expect(Reorder.drop(moving: 1, to: .slot(2), in: rows) == .into("Infra"))
        #expect(Reorder.drop(moving: 1, to: .slot(3), in: rows) == .into("Web"))
        #expect(Reorder.drop(moving: 1, to: .slot(1), in: rows) == nil)
    }

    @Test func thePendingDraftRowIsNeverAnAnchor() {
        let rows: [ReorderRow] = [.header("Acme"), .fixed, .item("a1", group: "Acme")]
        #expect(Reorder.drop(moving: 2, to: .slot(1), in: rows) == nil)
        let flat: [ReorderRow] = [.fixed, .item("a", group: ""), .item("b", group: "")]
        #expect(Reorder.drop(moving: 2, to: .slot(0), in: flat) == .beside("a", after: false))
        #expect(Reorder.target(moving: 2, by: -1000, in: flat, heights: [40, 40, 40], spacing: 0) == .slot(0))
    }

    @Test func flatRowsReorderLikeAPlainList() {
        let rows: [ReorderRow] = ["a", "b", "c"].map { .item($0, group: "") }
        #expect(Reorder.drop(moving: 0, to: .slot(2), in: rows) == .beside("c", after: true))
        #expect(Reorder.drop(moving: 0, to: .slot(1), in: rows) == .beside("b", after: true))
        #expect(Reorder.drop(moving: 2, to: .slot(0), in: rows) == .beside("a", after: false))
        #expect(Reorder.drop(moving: 1, to: .slot(1), in: rows) == nil)
        #expect(Reorder.drop(moving: 0, to: .into("x"), in: rows) == .into("x"))
    }

    @Test func headersAndFixedRowsCannotBeDragged() {
        #expect(target(0, by: 50) == nil)
        #expect(Reorder.drop(moving: 0, to: .slot(2), in: grouped) == nil)
        #expect(Reorder.drop(moving: 9, to: .slot(2), in: grouped) == nil)
        #expect(Reorder.target(moving: 1, by: 0, in: grouped, heights: [20], spacing: 0) == nil)
    }
}
