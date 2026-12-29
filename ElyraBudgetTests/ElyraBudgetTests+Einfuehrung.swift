import Foundation
import Testing
@testable import ElyraBudget

@MainActor
struct EinfuehrungTests {
    /// The example says "100 € monthly": the goal must save that by itself,
    /// look like the example and book nothing before next month, even when it
    /// is set up on a first.
    @Test(arguments: [1, 23])
    func savingsExampleKeepsItsRateAndLook(day: Int) throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .autoupdatingCurrent
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: 12)))
        let first = try #require(calendar.date(from: DateComponents(year: 2027, month: 1, day: 1)))

        for example in OnboardingView.savingsExamples {
            let goal = OnboardingView.savingsGoal(for: example, group: BudgetGroup.personal(), now: now, calendar: calendar)

            #expect(goal.automaticBooking)
            #expect(goal.contributionAmount == example.amount)
            #expect(goal.iconName == example.iconName)
            #expect(goal.iconColorHex == example.iconColorHex)
            #expect(goal.occurrenceDates(through: now, calendar: calendar).isEmpty)
            #expect(goal.occurrenceDates(through: first, calendar: calendar) == [first])
        }
    }

    /// Set up in Berlin, opened further east: the first rate must not be lost.
    @Test func savingsExampleKeepsItsFirstRateAfterTravellingEast() throws {
        var berlin = Calendar(identifier: .gregorian)
        berlin.timeZone = try #require(TimeZone(identifier: "Europe/Berlin"))
        var athens = berlin
        athens.timeZone = try #require(TimeZone(identifier: "Europe/Athens"))
        let now = try #require(berlin.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 12)))
        let first = try #require(athens.date(from: DateComponents(year: 2027, month: 1, day: 1)))
        let example = try #require(OnboardingView.savingsExamples.first)

        let goal = OnboardingView.savingsGoal(for: example, group: BudgetGroup.personal(), now: now, calendar: berlin)

        #expect(goal.occurrenceDates(through: first, calendar: athens) == [first])
    }
}
