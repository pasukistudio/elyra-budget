import Foundation
import Testing
@testable import ElyraBudget

@MainActor
struct OverviewCardLayoutTests {
    @Test func nothingStoredShowsAllCardsInStandardOrder() {
        let layout = OverviewCardLayout(data: Data())
        #expect(layout == .standard)
        #expect(layout.visibleCards == OverviewCard.allCases)
    }

    @Test func orderAndHiddenCardsSurviveSaving() {
        var layout = OverviewCardLayout.standard
        layout.move(fromOffsets: IndexSet(integer: 5), toOffset: 0)
        layout.setVisible(false, for: .budgets)
        let restored = OverviewCardLayout(data: layout.data)
        #expect(restored == layout)
        #expect(restored.order.first == .savings)
        #expect(!restored.visibleCards.contains(.budgets))
        // A hidden card keeps its place.
        #expect(restored.order.count == OverviewCard.allCases.count)
    }

    @Test func allCardsCanBeHidden() {
        var layout = OverviewCardLayout.standard
        OverviewCard.allCases.forEach { layout.setVisible(false, for: $0) }
        #expect(OverviewCardLayout(data: layout.data).visibleCards.isEmpty)
    }

    @Test func brokenDataIsTheStandard() {
        #expect(OverviewCardLayout(data: Data("kaputt".utf8)) == .standard)
    }

    @Test func unknownCardsAreDroppedAndNewOnesFollowTheirPredecessor() {
        let json = #"{"order":["savings","later","status","status","recent"],"hidden":["later","recent"]}"#
        let layout = OverviewCardLayout(data: Data(json.utf8))
        #expect(layout.order == [.savings, .statistics, .status, .fixedCosts, .budgets, .distribution, .recent])
        #expect(layout.hidden == [.recent])
    }

    @Test func aMissingFirstCardGoesToTheTop() {
        let json = #"{"order":["savings","fixedCosts"],"hidden":[]}"#
        #expect(OverviewCardLayout(data: Data(json.utf8)).order.first == .status)
    }
}
