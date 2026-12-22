import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

/// Dates a savings plan passed over are never booked afterwards.
@MainActor
extension ElyraBudgetTests {
    private func nachbuchungContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema([
                UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
                Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
                SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self
            ]),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
    }

    private func monthStart(_ offset: Int) -> Date {
        let calendar = Calendar.current
        let month = calendar.dateInterval(of: .month, for: .now)!.start
        return calendar.date(byAdding: .month, value: offset, to: month)!
    }

    private func book(_ goal: SavingsGoal, in context: ModelContext, through date: Date = .now) throws {
        try SavingsGoalScheduler.processAutomaticBookings(
            goals: [goal],
            transactions: try context.fetch(FetchDescriptor<Transaction>()),
            modelContext: context,
            through: date
        )
    }

    private func count(_ context: ModelContext) throws -> Int {
        try context.fetch(FetchDescriptor<SavingsContribution>()).filter { $0.amount > 0 }.count
    }

    /// 600 by 120 a month from ten months ago: full after five bookings.
    private func reachedGoal(in context: ModelContext) throws -> SavingsGoal {
        let goal = SavingsGoal(
            name: "Versicherung", targetAmount: 600, contributionAmount: 120,
            anchorDate: monthStart(-10), automaticBooking: true
        )
        context.insert(goal)
        try book(goal, in: context)
        #expect(try count(context) == 5)
        return goal
    }

    private func draft(of goal: SavingsGoal, target: Decimal? = nil, automatic: Bool, anchor: Date? = nil) -> SavingsGoalDraft {
        SavingsGoalDraft(
            name: goal.name, type: goal.type, iconName: goal.iconName, iconColorHex: goal.iconColorHex,
            targetAmount: target ?? goal.targetAmount, targetDate: nil, contributionAmount: 120,
            frequency: goal.frequency, schedule: goal.schedule, anchorDate: anchor ?? goal.anchorDate,
            automaticBooking: automatic, note: "", budget: nil, fixedCost: nil, group: nil
        )
    }

    @Test func paymentFromReachedGoalBooksNoPassedDates() throws {
        let container = try nachbuchungContainer()
        let context = container.mainContext
        let goal = try reachedGoal(in: context)

        // Written by another path, as after a sync: nothing was noted down.
        context.insert(SavingsContribution(amount: -600, date: monthStart(0), goal: goal))
        try context.save()
        try book(goal, in: context)

        // Only the date on the day of the payment itself.
        #expect(try count(context) == 6)
    }

    /// The app was not open on the due date: the plan goes on from the
    /// payment, only the dates before it stay passed.
    @Test func lateAutomaticPaymentKeepsDatesAfterIt() throws {
        let container = try nachbuchungContainer()
        let context = container.mainContext
        let goal = try reachedGoal(in: context)
        let cost = FixedCost(
            title: "Versicherung", amount: 600, frequency: .yearly,
            anchorDate: monthStart(-2), automaticBooking: true
        )
        context.insert(cost)
        goal.fixedCost = cost

        try FixedCostScheduler.processAutomaticBookings(
            fixedCosts: [cost], savingsGoals: [goal], transactions: [], modelContext: context
        )
        #expect(goal.skippedOccurrences.isEmpty)
        try book(goal, in: context)

        // Five until full, then the three from the month of the payment on.
        #expect(try count(context) == 8)
    }

    @Test func withdrawalBooksNoPassedDates() throws {
        let container = try nachbuchungContainer()
        let context = container.mainContext
        let goal = try reachedGoal(in: context)

        // Dated back into the time the goal was full.
        try SwiftDataSavingsRepository(modelContext: context).add(
            SavingsContributionDraft(
                amount: 600, isDeposit: false, date: monthStart(-4), note: "", budget: nil, group: nil
            ),
            to: goal
        )
        try book(goal, in: context)

        // Today's month can be booked if it is today's date; nothing older.
        let dates = try context.fetch(FetchDescriptor<SavingsContribution>())
            .filter { $0.amount > 0 }.map(\.date)
        #expect(dates.filter { $0 > monthStart(-6) && $0 < Calendar.current.startOfDay(for: .now) }.isEmpty)
    }

    @Test func raisingTargetOfReachedGoalBooksNoPassedDates() throws {
        let container = try nachbuchungContainer()
        let context = container.mainContext
        let goal = try reachedGoal(in: context)

        try SwiftDataSavingsRepository(modelContext: context).save(
            draft(of: goal, target: 1_200, automatic: true), to: goal
        )
        try book(goal, in: context)

        let today = Calendar.current.startOfDay(for: .now)
        #expect(try count(context) == (monthStart(0) == today ? 6 : 5))
    }

    @Test func deletingDepositOfReachedGoalBooksNoPassedDates() throws {
        let container = try nachbuchungContainer()
        let context = container.mainContext
        let goal = try reachedGoal(in: context)
        let transactions = try context.fetch(FetchDescriptor<Transaction>())
        let march = try #require(transactions.first { $0.date == monthStart(-8) })

        try SwiftDataTransactionRepository(modelContext: context).delete(march)
        try book(goal, in: context)

        let today = Calendar.current.startOfDay(for: .now)
        #expect(try count(context) == (monthStart(0) == today ? 5 : 4))
    }

    @Test func planBehindScheduleStillCatchesUp() throws {
        let container = try nachbuchungContainer()
        let context = container.mainContext
        let goal = SavingsGoal(
            name: "Urlaub", targetAmount: 600, contributionAmount: 100,
            anchorDate: monthStart(-2), automaticBooking: true
        )
        context.insert(goal)

        try book(goal, in: context)

        #expect(try count(context) == 3)
    }

    @Test func switchingAutomationOnBooksNoPastMonths() throws {
        let container = try nachbuchungContainer()
        let context = container.mainContext
        let goal = SavingsGoal(name: "Urlaub", targetAmount: 5_000, anchorDate: monthStart(-6))
        context.insert(goal)

        try SwiftDataSavingsRepository(modelContext: context).save(
            draft(of: goal, automatic: true), to: goal
        )
        try book(goal, in: context)

        let today = Calendar.current.startOfDay(for: .now)
        #expect(try count(context) == (monthStart(0) == today ? 1 : 0))
        #expect(goal.anchorDate == (monthStart(0) == today ? monthStart(0) : monthStart(1)))
    }
}
