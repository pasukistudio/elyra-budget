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

@MainActor
struct RatenzahlungEingabeTests {
    @Test func theNumberOfRatesGivesTheRate() {
        var form = InstallmentForm(total: 1000, mode: .count, countInput: 12, paidBeforeCount: 3)
        #expect(form.rate == Decimal(string: "83.34"))
        #expect(form.paidBeforeAmount == Decimal(string: "250.02"))
        #expect(form.isComplete)
        form.countInput = nil
        #expect(!form.isComplete && form.problem == nil)
    }

    @Test func impossibleValuesAreNamed() {
        #expect(InstallmentForm(total: 100, rateInput: 150).problem != nil)
        #expect(InstallmentForm(total: 100, rateInput: 0).problem != nil)
        #expect(InstallmentForm(total: 100, rateInput: 50, paidBeforeCount: 2).problem != nil)
        #expect(InstallmentForm(total: 10_000, rateInput: 1).problem != nil)
        #expect(InstallmentForm(total: 100, rateInput: 50, paidBeforeCount: 1).isComplete)
    }

    /// A new rate must not change what was already paid.
    @Test func aChangedRateKeepsWhatWasPaidBefore() {
        var form = InstallmentForm(total: 1000, rateInput: 120, paidBeforeCount: 2, storedPaidBefore: (2, 200))
        #expect(form.paidBeforeAmount == 200)
        form.paidBeforeCount = 3
        #expect(form.paidBeforeAmount == 360)
    }

    @Test func savingNeverTurnsAFixedCostIntoAPlan() throws {
        let container = try ModelContainer(
            for: UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
            Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
            SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let repository = SwiftDataFixedCostRepository(modelContext: container.mainContext)
        var draft = FixedCostDraft(
            title: "Sofa", amount: 100, frequency: .monthly, schedule: .fixedDay, anchorDate: .now,
            automaticBooking: false, reminderEnabled: false, isPaused: false, pauseUntil: .now,
            note: "", budget: nil, group: nil
        )
        let plain = try repository.save(draft, to: nil)
        draft.installment = .init(total: 950, paidBeforeAmount: 200, paidBeforeCount: 2)
        try repository.save(draft, to: plain)
        #expect(!plain.isInstallment)

        let plan = try repository.save(draft, to: nil)
        #expect(plan.installmentTotal == 950 && plan.installmentPaidBeforeCount == 2)
        withExtendedLifetime(container) {}
    }
}

@MainActor
struct SonderzahlungTests {
    @Test func aSpecialPaymentShortensThePlanAndStopsAtTheTotal() throws {
        let container = try ModelContainer(
            for: UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
            Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
            SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext
        let repository = SwiftDataFixedCostRepository(modelContext: context)
        let cost = FixedCost(title: "Sofa", amount: 100, anchorDate: .now, dayOfMonth: 1)
        cost.installmentTotal = 1000
        try repository.insert(cost)
        let endBefore = try #require(InstallmentSchedule(cost, transactions: [])?.endDate)
        let preview = InstallmentSchedule(cost, transactions: [], additionalPayment: 250)

        try repository.addSpecialPayment(250, on: .now, to: cost)
        let bookings = try context.fetch(FetchDescriptor<Transaction>())
        let plan = try #require(InstallmentSchedule(cost, transactions: bookings))
        #expect(plan.open == 750 && plan.paidCount == 0 && plan.upcoming.count == 8)
        #expect(plan.upcoming.last?.amount == 50)
        let end = try #require(plan.endDate)
        #expect(end == preview?.endDate && end < endBefore)
        #expect(bookings.first?.fixedCostOccurrenceDate == nil)

        #expect(throws: FixedCostRepositoryError.self) { try repository.addSpecialPayment(751, on: .now, to: cost) }
        #expect(throws: FixedCostRepositoryError.self) { try repository.addSpecialPayment(0, on: .now, to: cost) }
        try repository.addSpecialPayment(750, on: .now, to: cost)
        let all = try context.fetch(FetchDescriptor<Transaction>())
        #expect(InstallmentSchedule(cost, transactions: all)?.isPaidOff == true)

        // Deleting it brings the amount back, and no date is skipped.
        let payment = try #require(all.first { $0.amount == 750 })
        try SwiftDataTransactionRepository(modelContext: context).delete(payment)
        #expect(InstallmentSchedule(cost, transactions: try context.fetch(FetchDescriptor<Transaction>()))?.open == 750)
        #expect(cost.skippedOccurrences.isEmpty)
        withExtendedLifetime(container) {}
    }
}
