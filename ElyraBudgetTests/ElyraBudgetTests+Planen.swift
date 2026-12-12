import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

@MainActor
struct PlanenTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .autoupdatingCurrent
        return calendar
    }()

    private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    private func container() throws -> ModelContainer {
        try ModelContainer(
            for: UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
            Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
            SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    private func goal(
        target: Decimal? = 1_000,
        monthly: Decimal = 0,
        frequency: SavingsFrequency = .monthly,
        automatic: Bool = true,
        contributions: [(Decimal, Date)] = [],
        in context: ModelContext
    ) -> SavingsGoal {
        let goal = SavingsGoal(
            name: "Urlaub", targetAmount: target, contributionAmount: monthly,
            frequency: frequency, automaticBooking: automatic
        )
        context.insert(goal)
        for (amount, date) in contributions {
            context.insert(SavingsContribution(amount: amount, date: date, goal: goal))
        }
        return goal
    }

    @Test func savingsRateCountsOnlyRunningAutomaticPlans() throws {
        let container = try container()
        let context = container.mainContext
        let goals = [
            goal(monthly: 100, in: context),
            goal(monthly: 90, frequency: .quarterly, in: context),
            // By hand, and already reached.
            goal(monthly: 500, automatic: false, in: context),
            goal(target: 50, monthly: 500, contributions: [(50, day(2026, 1, 1))], in: context),
            // A reserve has no target and keeps being filled.
            goal(target: nil, monthly: 25, in: context)
        ]
        try context.save()

        #expect(SavingsFigures.monthlyRate(goals) == 155)
        #expect(SavingsFigures.saved(goals) == 50)
        withExtendedLifetime(container) {}
    }

    @Test func historyAddsUpMonthByMonth() throws {
        let container = try container()
        let context = container.mainContext
        let value = goal(
            contributions: [(400, day(2026, 10, 2)), (200, day(2026, 12, 2)), (-50, day(2026, 12, 9))],
            in: context
        )
        try context.save()

        let points = SavingsFigures.history(of: value, now: day(2026, 12, 12), calendar: calendar)
        // From the month before the first contribution, which starts at zero.
        #expect(points.map { calendar.component(.month, from: $0.month) } == [9, 10, 11, 12])
        #expect(points.map(\.total) == [0, 400, 400, 550])
        #expect(points.last?.total == value.savedAmount)
        withExtendedLifetime(container) {}
    }

    @Test func historyKeepsTheLastSixMonthsAndIsEmptyWithoutContributions() throws {
        let container = try container()
        let context = container.mainContext
        let value = goal(contributions: [(100, day(2025, 1, 2))], in: context)
        let empty = goal(in: context)
        try context.save()

        let points = SavingsFigures.history(of: value, now: day(2026, 12, 12), calendar: calendar)
        #expect(points.count == 6)
        #expect(points.allSatisfy { $0.total == 100 })
        #expect(SavingsFigures.history(of: empty, now: day(2026, 12, 12), calendar: calendar).isEmpty)
        withExtendedLifetime(container) {}
    }

    @Test func fixedCostsAreGroupedAndDueOnesListed() throws {
        let container = try container()
        let context = container.mainContext
        func cost(_ title: String, _ amount: Decimal, total: Decimal? = nil, paidBefore: Decimal = 0) -> FixedCost {
            let value = FixedCost(
                title: title, amount: amount, anchorDate: day(2026, 12, 10),
                dayOfMonth: 10, automaticBooking: false
            )
            value.installmentTotal = total
            value.installmentPaidBeforeAmount = paidBefore
            context.insert(value)
            return value
        }
        let rent = cost("Miete", 900)
        let sofa = cost("Sofa", 100, total: 500, paidBefore: 250)
        let done = cost("TV", 50, total: 100, paidBefore: 100)
        let off = cost("Verein", 30)
        off.isPaused = true
        try context.save()

        let figures = FixedCostFigures(
            costs: [rent, sofa, done, off], transactions: [],
            now: day(2026, 12, 12), calendar: calendar
        )
        #expect(figures.active.map(\.title) == ["Miete"])
        #expect(figures.plans.map(\.title) == ["Sofa"])
        #expect(figures.paidOff.map(\.title) == ["TV"])
        #expect(figures.paused.map(\.title) == ["Verein"])
        #expect(figures.openInPlans == 250)
        #expect(figures.monthly == 1_000)
        // The plan counts only what is left of it.
        #expect(figures.yearly == Decimal(11_050))
        #expect(figures.due.map(\.fixedCost.title).sorted() == ["Miete", "Sofa"])
        #expect(figures.amount(of: done) == 100)
        #expect(figures.schedule(of: sofa)?.upcoming.count == 3)
        #expect(figures.nextDate(of: rent).map { FixedCostFigures.isOverdue($0, now: day(2026, 12, 12), calendar: calendar) } == true)
        withExtendedLifetime(container) {}
    }
}
