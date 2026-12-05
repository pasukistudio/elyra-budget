import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    private func roundedBooking(
        _ amount: String, original: String?, in group: BudgetGroup, on date: Date
    ) -> Transaction {
        let transaction = Transaction(
            title: "Buchung", amount: Decimal(string: amount)!, date: date, type: .expense, group: group
        )
        transaction.roundUpOriginalAmount = original.flatMap { Decimal(string: $0) }
        return transaction
    }

    private func statisticsContext() throws -> (ModelContext, ModelContainer) {
        let container = try ModelContainer(
            for: Schema([
                UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
                Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
                SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self
            ]),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
        return (container.mainContext, container)
    }

    @Test func roundUpSavingsAddsTheDifferencesOfTheMonthAndIgnoresUnroundedBookings() throws {
        let (context, container) = try statisticsContext()
        _ = container
        let calendar = Calendar.current
        let december = calendar.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 12))!
        let november = calendar.date(from: DateComponents(year: 2026, month: 11, day: 10, hour: 12))!
        let group = BudgetGroup(name: "Haushalt")
        context.insert(group)
        let all = [
            roundedBooking("5", original: "4.3", in: group, on: december),     // 0.70
            roundedBooking("13", original: "12.3", in: group, on: december),   // 0.70
            roundedBooking("8", original: nil, in: group, on: december),       // not rounded
            roundedBooking("3", original: "2.5", in: group, on: november)      // 0.50, other month
        ]
        all.forEach(context.insert)

        let savings = RoundUpSavings(transactions: all, month: december, group: group)

        #expect(savings.month == Decimal(string: "1.4"))
        #expect(savings.total == Decimal(string: "1.9"))
        #expect(savings.hasRoundedUp)
    }

    @Test func roundUpSavingsCountsPerAreaOrAllWhenNoneIsChosen() throws {
        let (context, container) = try statisticsContext()
        _ = container
        let now = Date.now
        let home = BudgetGroup(name: "Haushalt")
        let trip = BudgetGroup(name: "Reise")
        context.insert(home)
        context.insert(trip)
        let all = [
            roundedBooking("5", original: "4.3", in: home, on: now),    // 0.70
            roundedBooking("10", original: "9.2", in: trip, on: now)    // 0.80
        ]
        all.forEach(context.insert)

        #expect(RoundUpSavings(transactions: all, month: now, group: home).month == Decimal(string: "0.7"))
        #expect(RoundUpSavings(transactions: all, month: now, group: trip).month == Decimal(string: "0.8"))
        #expect(RoundUpSavings(transactions: all, month: now, group: nil).month == Decimal(string: "1.5"))
    }

    @Test func roundUpSavingsIsHiddenForAnAreaThatNeverRounded() throws {
        let (context, container) = try statisticsContext()
        _ = container
        let now = Date.now
        let home = BudgetGroup(name: "Haushalt")
        let other = BudgetGroup(name: "Reise")
        context.insert(home)
        context.insert(other)
        let all = [
            roundedBooking("5", original: "4.3", in: other, on: now),
            roundedBooking("8", original: nil, in: home, on: now)
        ]
        all.forEach(context.insert)

        let savings = RoundUpSavings(transactions: all, month: now, group: home)

        #expect(!savings.hasRoundedUp)
        #expect(savings.month == 0)
        #expect(savings.total == 0)
    }

    @Test func roundUpSavingsOfAMonthWithoutRoundingStillShowsTheTotal() throws {
        let (context, container) = try statisticsContext()
        _ = container
        let calendar = Calendar.current
        let october = calendar.date(from: DateComponents(year: 2026, month: 10, day: 5, hour: 12))!
        let december = calendar.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 12))!
        let group = BudgetGroup(name: "Haushalt")
        context.insert(group)
        let all = [roundedBooking("5", original: "4.3", in: group, on: october)]
        all.forEach(context.insert)

        let savings = RoundUpSavings(transactions: all, month: december, group: group)

        #expect(savings.month == 0)
        #expect(savings.total == Decimal(string: "0.7"))
        #expect(savings.hasRoundedUp)
    }
}
