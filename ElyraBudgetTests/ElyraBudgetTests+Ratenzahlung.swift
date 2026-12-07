import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

@MainActor
struct RatenzahlungTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .autoupdatingCurrent
        return calendar
    }()

    private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    private func container() throws -> ModelContainer {
        try ModelContainer(
            for: UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
            Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
            SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    /// 250 in rates of 100, from 10.01.2027.
    private func plan(automatic: Bool, in context: ModelContext) throws -> FixedCost {
        let cost = FixedCost(
            title: "Sofa", amount: 100, anchorDate: day(2027, 1, 10), dayOfMonth: 10,
            automaticBooking: automatic
        )
        cost.installmentTotal = 250
        context.insert(cost)
        try context.save()
        return cost
    }

    private func book(_ cost: FixedCost, through date: Date, in context: ModelContext) throws -> [Transaction] {
        try FixedCostScheduler.processAutomaticBookings(
            fixedCosts: [cost],
            savingsGoals: [],
            transactions: try context.fetch(FetchDescriptor<Transaction>()),
            modelContext: context,
            through: date,
            calendar: calendar
        )
        return try context.fetch(FetchDescriptor<Transaction>(sortBy: [SortDescriptor(\.date)]))
    }

    @Test func automaticBookingStopsAtTheTotal() throws {
        let container = try container()
        let context = container.mainContext
        let cost = try plan(automatic: true, in: context)

        let booked = try book(cost, through: day(2027, 12, 31), in: context)
        #expect(booked.map(\.amount) == [100, 100, 50])
        // A second run adds nothing.
        #expect(try book(cost, through: day(2028, 12, 31), in: context).count == 3)
        #expect(cost.nextOpenDueDate(transactions: booked) == nil)
        #expect(cost.monthlyAmount(transactions: booked) == 0)
        #expect(FixedCostScheduler.history(for: cost, transactions: booked, through: day(2027, 12, 31)).count == 3)
        withExtendedLifetime(container) {}
    }

    /// Works without the caller's list of transactions being complete.
    @Test func automaticBookingCountsBookingsTheCallerDidNotPass() throws {
        let container = try container()
        let context = container.mainContext
        let cost = try plan(automatic: true, in: context)
        _ = try book(cost, through: day(2027, 2, 28), in: context)

        try FixedCostScheduler.processAutomaticBookings(
            fixedCosts: [cost], savingsGoals: [], transactions: [], modelContext: context,
            through: day(2027, 12, 31), calendar: calendar
        )
        let amounts = try context.fetch(FetchDescriptor<Transaction>()).map(\.amount)
        #expect(amounts.reduce(0, +) == 250)
        withExtendedLifetime(container) {}
    }

    @Test func manualBookingTakesWhatIsOpenAndNothingAfterTheEnd() throws {
        let container = try container()
        let context = container.mainContext
        let cost = try plan(automatic: false, in: context)

        let pending = FixedCostScheduler.pendingManualBookings(
            fixedCosts: [cost], transactions: [], through: day(2027, 6, 30), calendar: calendar
        )
        #expect(pending.map(\.amount) == [100, 100, 50])
        for item in pending {
            try FixedCostScheduler.book(fixedCost: cost, dueDate: item.dueDate, savingsGoals: [], modelContext: context)
        }
        try FixedCostScheduler.book(fixedCost: cost, dueDate: day(2027, 4, 10), savingsGoals: [], modelContext: context)

        let booked = try context.fetch(FetchDescriptor<Transaction>(sortBy: [SortDescriptor(\.date)]))
        #expect(booked.map(\.amount) == [100, 100, 50])
        withExtendedLifetime(container) {}
    }

    @Test func aFixedCostWithoutTotalKeepsRepeating() throws {
        let cost = FixedCost(title: "Miete", amount: 100, anchorDate: day(2027, 1, 10), dayOfMonth: 10)
        #expect(!cost.isInstallment)
        #expect(InstallmentSchedule(cost, transactions: [])?.total == nil)
        let payments = cost.plannedPayments(through: day(2027, 12, 31), transactions: [], calendar: calendar)
        #expect(payments.count == 12)
        #expect(cost.monthlyAmount(transactions: []) == 100)
    }
}
