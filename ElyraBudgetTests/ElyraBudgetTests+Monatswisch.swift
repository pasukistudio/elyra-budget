import CoreGraphics
import Testing
@testable import ElyraBudget

extension ElyraBudgetTests {
    @Test func aMonthSwipeNeedsAClearlySidewaysDrag() {
        #expect(MonthSwipe.offset(for: CGSize(width: 120, height: 10)) == -1)
        #expect(MonthSwipe.offset(for: CGSize(width: -120, height: -20)) == 1)
        // Too short.
        #expect(MonthSwipe.offset(for: CGSize(width: 70, height: 0)) == nil)
        // Slanted: scrolling, not swiping.
        #expect(MonthSwipe.offset(for: CGSize(width: 100, height: 70)) == nil)
        #expect(MonthSwipe.offset(for: CGSize(width: 0, height: 200)) == nil)
    }
}
