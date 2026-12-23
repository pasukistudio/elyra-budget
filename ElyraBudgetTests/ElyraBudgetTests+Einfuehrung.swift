import Foundation
import Testing
@testable import ElyraBudget

@MainActor
struct EinfuehrungTests {
    /// The example says "100 € monthly": the goal must save that by itself,
    /// look like the example and book nothing before the next first.
    @Test func savingsExampleKeepsItsRateAndLook() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .autoupdatingCurrent
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 12)))
        let first = try #require(calendar.date(from: DateComponents(year: 2027, month: 1, day: 1)))

        for example in OnboardingView.savingsExamples {
            let goal = OnboardingView.savingsGoal(for: example, group: BudgetGroup.personal(), now: now)

            #expect(goal.automaticBooking)
            #expect(goal.contributionAmount == example.amount)
            #expect(goal.iconName == example.iconName)
            #expect(goal.iconColorHex == example.iconColorHex)
            #expect(goal.occurrenceDates(through: now, calendar: calendar).isEmpty)
            #expect(goal.occurrenceDates(through: first, calendar: calendar) == [first])
        }
    }
}
