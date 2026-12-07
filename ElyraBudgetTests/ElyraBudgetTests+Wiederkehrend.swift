import Foundation
import Testing
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    private func day(_ month: Int, _ day: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: month, day: day)) ?? .now
    }

    private func payments(_ title: String, amount: Decimal) -> [Transaction] {
        [Transaction(title: title, amount: amount, date: day(9, 15), type: .expense),
         Transaction(title: title, amount: amount, date: day(10, 15), type: .expense)]
    }

    private func monthly(_ title: String, amount: Decimal, day dayOfMonth: Int) -> FixedCost {
        FixedCost(title: title, amount: amount, anchorDate: day(11, dayOfMonth), dayOfMonth: dayOfMonth)
    }

    @Test func renamedFixedCostIsNotSuggestedAgain() {
        let bookings = payments("Netflix", amount: 12.99)
        let renamed = monthly("Streaming", amount: 12.99, day: 15)
        #expect(RecurringTransactionDetector.detect(in: bookings, existingFixedCosts: [renamed]).isEmpty)
    }

    @Test func anotherPaymentIsStillSuggested() {
        let bookings = payments("Netflix", amount: 12.99)
        for other in [monthly("Miete", amount: 700, day: 15), monthly("Zeitung", amount: 12.99, day: 1)] {
            #expect(RecurringTransactionDetector.detect(in: bookings, existingFixedCosts: [other]).count == 1)
        }
    }

    @Test func oneFixedCostHidesOnlyOnePattern() {
        let bookings = payments("Netflix", amount: 9.99) + payments("Spotify", amount: 9.99)
        let one = monthly("Abo", amount: 9.99, day: 15)
        #expect(RecurringTransactionDetector.detect(in: bookings, existingFixedCosts: [one]).count == 1)
    }

    @Test func failedReadIsRetriedAndReported() {
        struct ReadError: Error {}
        var calls = 0
        var reports = 0
        let value: Int? = ReminderData.read({
            calls += 1
            if calls == 1 { throw ReadError() }
            return 7
        }, report: { _ in reports += 1 })
        #expect(value == 7 && reports == 1)

        let nothing: Int? = ReminderData.read({ throw ReadError() }, report: { _ in reports += 1 })
        #expect(nothing == nil && reports == 3)
    }
}
