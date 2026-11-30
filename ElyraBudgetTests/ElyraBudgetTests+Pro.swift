import Foundation
import Testing
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    @Test func sharingRunsSevenDaysAfterProEndsThenPauses() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func state(daysAgo: Double) -> SharingAccess {
            SharingAccess.state(proUntil: now.addingTimeInterval(-daysAgo * 86_400), now: now)
        }
        #expect(SharingAccess.state(proUntil: nil, now: now) == .paused)
        #expect(SharingAccess.state(proUntil: .distantFuture, now: now) == .active)
        #expect(state(daysAgo: -1) == .active)
        #expect(state(daysAgo: 1) == .grace(daysLeft: 6))
        #expect(state(daysAgo: 6.5) == .grace(daysLeft: 1))
        #expect(state(daysAgo: 7) == .paused)
    }

    @Test func monthReviewIsOfferedOnlyEarlyInTheMonthAndOnce() {
        let calendar = Calendar(identifier: .gregorian)
        func day(_ value: Int) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 12, day: value, hour: 12))!
        }
        let key = ProMoments.monthReviewKey(on: day(2), dismissed: "", hasPro: false, calendar: calendar)
        #expect(key == "2026-12")
        #expect(ProMoments.monthReviewKey(on: day(2), dismissed: "2026-12", hasPro: false, calendar: calendar) == nil)
        #expect(ProMoments.monthReviewKey(on: day(8), dismissed: "", hasPro: false, calendar: calendar) == nil)
        #expect(ProMoments.monthReviewKey(on: day(2), dismissed: "", hasPro: true, calendar: calendar) == nil)
    }
}
