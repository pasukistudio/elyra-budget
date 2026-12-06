import Foundation
import Testing
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    private func monthEndCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    private func monthEndDate(_ calendar: Calendar, _ y: Int, _ m: Int, _ d: Int) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d))!
    }

    /// A plan on the 31st continues from the 28th of February after a change.
    /// Saving it again with that start date used to make the 28th its day.
    @Test func savingsPlanOnThe31stKeepsItsDayWhenSavedUnchanged() {
        let calendar = monthEndCalendar()
        let february = monthEndDate(calendar, 2027, 2, 28)
        let day = SwiftDataSavingsRepository.dayOfMonth(
            storedDay: 31, storedAnchor: february, draftAnchor: february, calendar: calendar
        )
        #expect(day == 31)
    }

    @Test func savingsPlanTakesTheDayOfANewStartDate() {
        let calendar = monthEndCalendar()
        let day = SwiftDataSavingsRepository.dayOfMonth(
            storedDay: 31,
            storedAnchor: monthEndDate(calendar, 2027, 2, 28),
            draftAnchor: monthEndDate(calendar, 2027, 3, 15),
            calendar: calendar
        )
        #expect(day == 15)
        #expect(SwiftDataSavingsRepository.dayOfMonth(
            storedDay: nil, storedAnchor: nil,
            draftAnchor: monthEndDate(calendar, 2027, 1, 31), calendar: calendar
        ) == 31)
    }

    @Test func savingsPlanOnThe31stBooksOnTheLastDayOfShortMonths() {
        let calendar = monthEndCalendar()
        let goal = SavingsGoal(
            name: "Rücklage", contributionAmount: 10, frequency: .monthly,
            anchorDate: monthEndDate(calendar, 2027, 1, 31)
        )
        goal.dayOfMonth = 31
        let days = goal.occurrenceDates(through: monthEndDate(calendar, 2027, 6, 30), calendar: calendar)
            .map { OccurrenceDay.components(for: $0, calendar: calendar) }
            .map { "\($0.month)-\($0.day)" }
        #expect(days == ["1-31", "2-28", "3-31", "4-30", "5-31", "6-30"])
    }
}
