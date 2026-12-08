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

    @Test func latestPurchaseUnlocksOnlyWhileItIsValid() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func grants(_ plan: ProProductPlan, revoked: Bool = false, upgraded: Bool = false, expiresIn: Double?) -> Bool {
            ProAccessManager.grantsPro(
                plan: plan, revoked: revoked, upgraded: upgraded,
                expires: expiresIn.map { now.addingTimeInterval($0) }, now: now
            )
        }
        #expect(grants(.yearly, expiresIn: 60))
        #expect(!grants(.yearly, expiresIn: -60))
        #expect(!grants(.monthly, expiresIn: nil))
        #expect(!grants(.yearly, revoked: true, expiresIn: 60))
        #expect(!grants(.monthly, upgraded: true, expiresIn: 60))
        #expect(grants(.lifetime, expiresIn: nil))
        #expect(!grants(.lifetime, revoked: true, expiresIn: nil))
    }

    @Test func proStateIsOpenUntilChecked() {
        #expect(ProAccessManager.knownHasPro(hasPro: false, checked: false) == nil)
        #expect(ProAccessManager.knownHasPro(hasPro: false, checked: true) == false)
        #expect(ProAccessManager.knownHasPro(hasPro: true, checked: false) == true)
        #expect(ProAccessManager.knownHasPro(hasPro: true, checked: true) == true)
    }
}
