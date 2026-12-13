import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    @Test func dayRingNamesTheAmountOnlyFarOverTheDailyBudget() {
        let twice = DayBudget.Ring(variable: 80, allowance: 40)
        #expect(twice.share == 2)
        #expect(twice.amountOver == nil)

        let more = DayBudget.Ring(variable: 81, allowance: 40)
        #expect(more.amountOver == 41)

        let nothingSpent = DayBudget.Ring(variable: 0, allowance: 0)
        #expect(nothingSpent.share == 0)
        #expect(nothingSpent.amountOver == nil)

        // Without a daily budget there is no share to name.
        let overNothing = DayBudget.Ring(variable: 5, allowance: 0)
        #expect(overNothing.amountOver == 5)
    }

    @Test func savingsAreCountedByAreaAndCurrencyWhateverTheirAge() {
        let euro = BudgetGroup(name: "Haushalt", currencyRawValue: "EUR")
        let pound = BudgetGroup(name: "London", currencyRawValue: "GBP")
        let old = SavingsGoal(name: "Alt", targetAmount: 100, group: euro)
        let new = SavingsGoal(name: "Neu", targetAmount: 100, group: euro)
        new.createdAt = .now.addingTimeInterval(86_400 * 90)
        let other = SavingsGoal(name: "Trip", targetAmount: 100, group: pound)

        let counted = SavingsFigures.counted([old, new, other], selected: nil, currencyCode: "EUR")
        #expect(counted.map(\.name) == ["Alt", "Neu"])
    }

    @Test func activeFixedCostsStandByDueDate() throws {
        let calendar = Calendar(identifier: .gregorian)
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 12)))
        let costs = [("Zuletzt", 20), ("Zuerst", 3), ("Mitte", 10)].map { title, day in
            FixedCost(
                title: title, amount: 10, frequency: .monthly,
                anchorDate: calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: 12))!,
                dayOfMonth: day, automaticBooking: false
            )
        }

        let figures = FixedCostFigures(costs: costs, transactions: [], now: now, calendar: calendar)

        #expect(figures.active.map(\.title) == ["Zuerst", "Mitte", "Zuletzt"])
    }

    @Test func statisticsCardDrawsNoEmptyChart() {
        let empty = AnalyticsMonth.history(transactions: [], endingAt: .now)
        #expect(!AnalyticsMonth.hasSpending(empty))
        let spent = AnalyticsMonth.history(
            transactions: [Transaction(title: "Brot", amount: 3, date: .now)], endingAt: .now
        )
        #expect(AnalyticsMonth.hasSpending(spent))
    }

    @Test func chartAxisNeverUsesScientificNotation() {
        let german = Locale(identifier: "de_DE")
        #expect(AxisAmount.text(3_000, locale: german) == "3.000")
        #expect(!AxisAmount.text(30_000_000, locale: german).contains("E"))
        #expect(AxisAmount.text(30_000_000, locale: german).contains("Mio"))
    }
}

#if DEBUG
@MainActor
extension ElyraBudgetTests {
    /// Rent is either booked or open as a fixed cost, never both.
    @Test(arguments: [false, true]) func demoDataCountsRentOnce(wholeMonth: Bool) throws {
        let container = try ModelContainer(
            for: UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
            Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
            SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext
        let defaults = UserDefaults.standard
        defaults.set(true, forKey: DemoData.launchKey)
        defaults.set(wholeMonth, forKey: "elyraBudget.demoData.wholeMonth")
        defer {
            defaults.removeObject(forKey: DemoData.launchKey)
            defaults.removeObject(forKey: "elyraBudget.demoData.wholeMonth")
        }
        DemoData.seedIfRequested(context)

        let calendar = Calendar.current
        let month = try #require(calendar.dateInterval(of: .month, for: .now))
        for title in ["Miete", "Strom"] {
            let booked = try context.fetch(FetchDescriptor<Transaction>())
                .filter { $0.title == title && $0.date.isInSameMonth(as: .now) }.count
            let cost = try #require(try context.fetch(FetchDescriptor<FixedCost>()).first { $0.title == title })
            let planned = cost.plannedPayments(
                from: month.start, through: month.end.addingTimeInterval(-1), transactions: []
            ).count
            #expect(booked + planned == 1, "\(title)")
        }
        withExtendedLifetime(container) {}
    }
}
#endif
