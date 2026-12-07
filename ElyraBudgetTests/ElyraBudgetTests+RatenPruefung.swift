import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

/// Whole flows of an installment plan, with dates around today.
@MainActor
struct RatenPruefungTests {
    private let calendar = Calendar.autoupdatingCurrent
    private var today: Date { calendar.startOfDay(for: .now) }

    private func monthsAgo(_ months: Int) -> Date {
        calendar.date(byAdding: .month, value: -months, to: today)!
    }

    private func container() throws -> ModelContainer {
        try ModelContainer(
            for: UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
            Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
            SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    private func draft(
        total: Decimal, rate: Decimal, paidBefore: Int = 0, from anchor: Date, automatic: Bool = true
    ) -> FixedCostDraft {
        FixedCostDraft(
            title: "Sofa", amount: rate, frequency: .monthly, schedule: .fixedDay,
            anchorDate: anchor, automaticBooking: automatic, reminderEnabled: false,
            isPaused: false, pauseUntil: .now, note: "", budget: nil, group: nil,
            installment: .init(
                total: total, paidBeforeAmount: rate * Decimal(paidBefore), paidBeforeCount: paidBefore
            )
        )
    }

    private func bookings(_ context: ModelContext) throws -> [Transaction] {
        try context.fetch(FetchDescriptor<Transaction>(sortBy: [SortDescriptor(\.date)]))
    }

    private func run(_ cost: FixedCost, _ context: ModelContext) throws {
        try SwiftDataFixedCostRepository(modelContext: context)
            .processAutomaticBookings(for: cost, savingsGoals: [], transactions: try bookings(context))
    }

    private func plan(_ cost: FixedCost, _ context: ModelContext) throws -> InstallmentSchedule {
        try #require(InstallmentSchedule(cost, transactions: try bookings(context)))
    }

    /// The case reported: 1000, rate 250, one paid before, next rate today.
    @Test func theRateOfTodayIsBookedOnSaving() throws {
        let container = try container()
        let context = container.mainContext
        let cost = try SwiftDataFixedCostRepository(modelContext: context)
            .save(draft(total: 1000, rate: 250, paidBefore: 1, from: today), to: nil)
        try run(cost, context)

        let state = try plan(cost, context)
        #expect(try bookings(context).map(\.amount) == [250])
        #expect(state.open == 500)
        #expect(state.paidCount == 2)
        #expect(state.totalCount == 4)
        withExtendedLifetime(container) {}
    }

    /// Paid off months ago: raising the total must not book the months since.
    @Test func raisingTheTotalOfASettledPlanBooksNoPastMonths() throws {
        let container = try container()
        let context = container.mainContext
        let repository = SwiftDataFixedCostRepository(modelContext: context)
        let cost = try repository.save(draft(total: 200, rate: 100, from: monthsAgo(6)), to: nil)
        try run(cost, context)
        #expect(try plan(cost, context).isPaidOff)

        try repository.save(draft(total: 400, rate: 100, from: monthsAgo(6)), to: cost)
        try run(cost, context)

        #expect(try bookings(context).count == 3)
        #expect(try bookings(context).last?.date == today)
        withExtendedLifetime(container) {}
    }

    @Test func deletingABookingOfASettledPlanBooksNoPastMonths() throws {
        let container = try container()
        let context = container.mainContext
        let cost = try SwiftDataFixedCostRepository(modelContext: context)
            .save(draft(total: 200, rate: 100, from: monthsAgo(6)), to: nil)
        try run(cost, context)

        let last = try #require(try bookings(context).last)
        try SwiftDataTransactionRepository(modelContext: context).delete(last)
        try run(cost, context)

        #expect(try bookings(context).count == 2)
        #expect(try bookings(context).last?.date == today)
        withExtendedLifetime(container) {}
    }

    /// A manual rate that is deleted is due again, with its own date.
    @Test func deletingAManualRateOfASettledPlanMakesThatDateDueAgain() throws {
        let container = try container()
        let context = container.mainContext
        let repository = SwiftDataFixedCostRepository(modelContext: context)
        let cost = try repository.save(
            draft(total: 200, rate: 100, from: monthsAgo(6), automatic: false), to: nil
        )
        for item in FixedCostScheduler.pendingManualBookings(fixedCosts: [cost], transactions: []) {
            try repository.book(item, savingsGoals: [])
        }
        #expect(try plan(cost, context).isPaidOff)

        let last = try #require(try bookings(context).last)
        let date = try #require(last.fixedCostOccurrenceDate)
        try SwiftDataTransactionRepository(modelContext: context).delete(last)

        let due = FixedCostScheduler.pendingManualBookings(
            fixedCosts: [cost], transactions: try bookings(context)
        )
        #expect(due.map(\.dueDate) == [date])
        withExtendedLifetime(container) {}
    }

    @Test func deletingASpecialPaymentThatSettledThePlanBooksNoPastMonths() throws {
        let container = try container()
        let context = container.mainContext
        let repository = SwiftDataFixedCostRepository(modelContext: context)
        let cost = try repository.save(draft(total: 300, rate: 100, from: monthsAgo(6)), to: nil)
        // Only the first rate, then the rest at once, six months ago.
        try FixedCostScheduler.processAutomaticBookings(
            fixedCosts: [cost], savingsGoals: [], transactions: [], modelContext: context,
            through: monthsAgo(6)
        )
        try repository.addSpecialPayment(200, on: monthsAgo(6), to: cost)

        let special = try #require(try bookings(context).first { $0.fixedCostOccurrenceDate == nil })
        try SwiftDataTransactionRepository(modelContext: context).delete(special)
        try run(cost, context)

        #expect(try bookings(context).count == 2)
        #expect(try bookings(context).last?.date == today)
        withExtendedLifetime(container) {}
    }

    @Test func unevenAmountsEndWithTheRest() throws {
        let container = try container()
        let context = container.mainContext
        let cost = try SwiftDataFixedCostRepository(modelContext: context).save(
            draft(total: 1000, rate: InstallmentSchedule.rate(total: 1000, count: 3), from: today), to: nil
        )
        #expect(try plan(cost, context).upcoming.map(\.amount) == [333.34, 333.34, 333.32])
        withExtendedLifetime(container) {}
    }

    @Test func aRateOnThe31stFollowsTheEndOfTheMonth() throws {
        let anchor = calendar.date(from: DateComponents(year: 2027, month: 1, day: 31))!
        let cost = FixedCost(title: "Sofa", amount: 100, anchorDate: anchor, dayOfMonth: 31)
        cost.installmentTotal = 400
        let days = try #require(InstallmentSchedule(cost, transactions: []))
            .upcoming.map { calendar.component(.day, from: $0.date) }
        #expect(days == [31, 28, 31, 30])
    }

    /// A changed rate counts from now on; what is booked stays.
    @Test func changingTheRateAfterBookingsKeepsWhatWasPaid() throws {
        let container = try container()
        let context = container.mainContext
        let repository = SwiftDataFixedCostRepository(modelContext: context)
        let cost = try repository.save(draft(total: 1000, rate: 250, paidBefore: 1, from: today), to: nil)
        try run(cost, context)

        var changed = draft(total: 1000, rate: 200, paidBefore: 1, from: today)
        // The editor keeps the stored amount while the count stays.
        changed.installment?.paidBeforeAmount = 250
        try repository.save(changed, to: cost)
        try run(cost, context)

        let state = try plan(cost, context)
        #expect(try bookings(context).map(\.amount) == [250])
        #expect(state.open == 500)
        #expect(state.upcoming.map(\.amount) == [200, 200, 100])
        withExtendedLifetime(container) {}
    }

    /// Switching the date into the past books nothing for the months before.
    @Test func movingTheStartIntoThePastBooksNothingOld() throws {
        let container = try container()
        let context = container.mainContext
        let repository = SwiftDataFixedCostRepository(modelContext: context)
        let later = calendar.date(byAdding: .day, value: 40, to: today)!
        let cost = try repository.save(draft(total: 1000, rate: 100, from: later), to: nil)

        try repository.save(draft(total: 1000, rate: 100, from: monthsAgo(3)), to: cost)
        try run(cost, context)

        #expect(try bookings(context).map(\.date) == [today])
        withExtendedLifetime(container) {}
    }

    @Test func aChangedBookingChangesWhatIsOpen() throws {
        let container = try container()
        let context = container.mainContext
        let cost = try SwiftDataFixedCostRepository(modelContext: context)
            .save(draft(total: 1000, rate: 250, from: today), to: nil)
        try run(cost, context)
        let booking = try #require(try bookings(context).first)
        booking.amount = 100
        try context.save()
        #expect(try plan(cost, context).open == 900)

        try SwiftDataTransactionRepository(modelContext: context).delete(booking)
        try run(cost, context)
        // Deleted stays deleted: nothing is booked for that day again.
        #expect(try bookings(context).isEmpty)
        #expect(try plan(cost, context).open == 1000)
        withExtendedLifetime(container) {}
    }
}

@MainActor
struct RatenHinweisTests {
    private let calendar = Calendar.autoupdatingCurrent

    private func state(from anchor: Date, paidBefore: Decimal = 0) throws -> InstallmentSchedule {
        let cost = FixedCost(
            title: "Sofa", amount: 250, anchorDate: anchor,
            dayOfMonth: calendar.component(.day, from: anchor)
        )
        cost.installmentTotal = 1000
        cost.installmentPaidBeforeAmount = paidBefore
        cost.installmentPaidBeforeCount = paidBefore > 0 ? 1 : 0
        return try #require(InstallmentSchedule(cost, transactions: []))
    }

    @Test func aRateDueTodayIsAnnouncedWithWhatStaysOpen() throws {
        let today = calendar.startOfDay(for: .now)
        let state = try state(from: today, paidBefore: 250)
        let text = try #require(
            InstallmentText.dueNotice(state, automatic: true, isNew: true, currencyCode: "EUR")
        )
        #expect(text.contains(Decimal(500).formatted(.currency(code: "EUR"))))
        #expect(text.contains("Folgemonat"))
        #expect(
            InstallmentText.dueNotice(state, automatic: false, isNew: true, currencyCode: "EUR")?
                .contains("fällig") == true
        )
    }

    @Test func nothingIsAnnouncedForALaterStart() throws {
        let later = try #require(calendar.date(byAdding: .day, value: 1, to: .now))
        #expect(InstallmentText.dueNotice(try state(from: later), automatic: true, isNew: true, currencyCode: "EUR") == nil)
    }

    @Test func theYearTakesAtMostWhatIsOpen() {
        let cost = FixedCost(title: "Sofa", amount: 250, anchorDate: .now)
        cost.installmentTotal = 1000
        cost.installmentPaidBeforeAmount = 500
        #expect(cost.monthlyAmount(transactions: []) == 250)
        #expect(cost.yearlyAmount(transactions: []) == 500)
        #expect(FixedCost(title: "Miete", amount: 100).yearlyAmount(transactions: []) == 1200)
    }
}
