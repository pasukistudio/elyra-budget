import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

/// Pins how dates of fixed costs, installment plans and savings plans come
/// out, so the loops behind them can be merged without changing a result.
@MainActor
struct TermineTests {
    private func zone(_ identifier: String = "UTC") -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: identifier)!
        return calendar
    }

    private func day(_ calendar: Calendar, _ y: Int, _ m: Int, _ d: Int) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d))!
    }

    private func container() throws -> ModelContainer {
        try ModelContainer(
            for: UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
            Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
            SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    private func booking(_ cost: FixedCost, _ date: Date, amount: Decimal? = nil) -> Transaction {
        let transaction = Transaction(
            title: cost.title, amount: amount ?? cost.amount, date: date, type: .expense
        )
        transaction.fixedCostID = cost.id
        transaction.fixedCostOccurrenceDate = date
        return transaction
    }

    private func skip(_ cost: FixedCost, _ date: Date, _ calendar: Calendar) {
        cost.skippedOccurrences = SkippedOccurrences.adding(
            date, to: cost.skippedOccurrences, calendar: calendar
        )
    }

    // MARK: Fixkosten

    @Test func monthlyWeeklyYearlyDates() {
        let c = zone()
        let monthly = FixedCost(title: "M", amount: 10, anchorDate: day(c, 2026, 1, 31), dayOfMonth: 31)
        #expect(monthly.occurrenceDates(through: day(c, 2026, 5, 31), calendar: c) == [
            day(c, 2026, 1, 31), day(c, 2026, 2, 28), day(c, 2026, 3, 31),
            day(c, 2026, 4, 30), day(c, 2026, 5, 31)
        ])

        let weekly = FixedCost(title: "W", amount: 10, frequency: .weekly, anchorDate: day(c, 2026, 12, 3))
        #expect(weekly.occurrenceDates(through: day(c, 2026, 12, 31), calendar: c) == [
            day(c, 2026, 12, 3), day(c, 2026, 12, 10), day(c, 2026, 12, 17),
            day(c, 2026, 12, 24), day(c, 2026, 12, 31)
        ])

        let yearly = FixedCost(
            title: "Y", amount: 10, frequency: .yearly, anchorDate: day(c, 2024, 2, 29), dayOfMonth: 29
        )
        #expect(yearly.occurrenceDates(through: day(c, 2028, 12, 31), calendar: c) == [
            day(c, 2024, 2, 29), day(c, 2025, 2, 28), day(c, 2026, 2, 28),
            day(c, 2027, 2, 28), day(c, 2028, 2, 29)
        ])

        let last = FixedCost(
            title: "L", amount: 10, schedule: .lastDayOfMonth, anchorDate: day(c, 2026, 1, 10)
        )
        #expect(last.occurrenceDates(through: day(c, 2026, 3, 31), calendar: c) == [
            day(c, 2026, 1, 31), day(c, 2026, 2, 28), day(c, 2026, 3, 31)
        ])
    }

    @Test func startAndEndBoundsAreInclusive() {
        let c = zone()
        let cost = FixedCost(title: "M", amount: 10, anchorDate: day(c, 2026, 1, 15), dayOfMonth: 15)
        let dates = cost.occurrenceDates(
            from: day(c, 2026, 3, 15), through: day(c, 2026, 5, 15), calendar: c
        )
        #expect(dates == [day(c, 2026, 3, 15), day(c, 2026, 4, 15), day(c, 2026, 5, 15)])
        #expect(cost.occurrenceDates(through: day(c, 2026, 1, 14), calendar: c).isEmpty)
    }

    @Test func skippedPausedAndLaterConfigurationDropOut() {
        let c = zone()
        let cost = FixedCost(title: "M", amount: 10, anchorDate: day(c, 2026, 1, 1), dayOfMonth: 1)
        skip(cost, day(c, 2026, 2, 1), c)
        #expect(cost.occurrenceDates(through: day(c, 2026, 4, 1), calendar: c) == [
            day(c, 2026, 1, 1), day(c, 2026, 3, 1), day(c, 2026, 4, 1)
        ])

        cost.configurationEffectiveDate = day(c, 2026, 3, 1)
        #expect(cost.occurrenceDates(through: day(c, 2026, 4, 1), calendar: c) == [
            day(c, 2026, 3, 1), day(c, 2026, 4, 1)
        ])

        cost.configurationEffectiveDate = day(c, 2026, 1, 1)
        cost.isPaused = true
        #expect(cost.occurrenceDates(through: day(c, 2026, 4, 1), calendar: c).isEmpty)
        cost.pauseUntil = day(c, 2026, 3, 1)
        // The pause ends after its last day.
        #expect(cost.occurrenceDates(through: day(c, 2026, 5, 1), calendar: c) == [
            day(c, 2026, 4, 1), day(c, 2026, 5, 1)
        ])
    }

    @Test func nextOpenDueDateSeesBookedSkippedAndPaused() {
        let c = zone()
        let cost = FixedCost(title: "M", amount: 10, anchorDate: day(c, 2026, 1, 1), dayOfMonth: 1)
        let bookings = [booking(cost, day(c, 2026, 1, 1)), booking(cost, day(c, 2026, 3, 1))]
        #expect(cost.nextOpenDueDate(transactions: bookings, calendar: c) == day(c, 2026, 2, 1))
        skip(cost, day(c, 2026, 2, 1), c)
        #expect(cost.nextOpenDueDate(transactions: bookings, calendar: c) == day(c, 2026, 4, 1))
        cost.isPaused = true
        #expect(cost.nextOpenDueDate(transactions: bookings, calendar: c) == nil)
        cost.pauseUntil = day(c, 2026, 5, 10)
        #expect(cost.nextOpenDueDate(transactions: bookings, calendar: c) == day(c, 2026, 6, 1))
        // Bookings of another fixed cost do not count.
        let other = FixedCost(title: "X", amount: 1, anchorDate: day(c, 2026, 1, 1))
        #expect(cost.nextOpenDueDate(transactions: [booking(other, day(c, 2026, 6, 1))], calendar: c)
            == day(c, 2026, 6, 1))
    }

    @Test func nextDueDateAfterADate() {
        let c = zone()
        let cost = FixedCost(title: "M", amount: 10, anchorDate: day(c, 2026, 1, 10), dayOfMonth: 10)
        #expect(cost.nextDueDate(after: day(c, 2026, 3, 10), calendar: c) == day(c, 2026, 3, 10))
        #expect(cost.nextDueDate(after: day(c, 2026, 3, 11), calendar: c) == day(c, 2026, 4, 10))
        // Before the anchor the first date is the next one.
        #expect(cost.nextDueDate(after: day(c, 2025, 6, 1), calendar: c) == day(c, 2026, 1, 10))
        cost.isPaused = true
        cost.pauseUntil = day(c, 2026, 5, 20)
        #expect(cost.nextDueDate(after: day(c, 2026, 3, 11), calendar: c) == day(c, 2026, 6, 10))
    }

    @Test func nextDueDateLeavesOutSkippedDatesAndWhatComesBeforeTheConfiguration() {
        let c = zone()
        let cost = FixedCost(title: "M", amount: 10, anchorDate: day(c, 2026, 1, 10), dayOfMonth: 10)
        skip(cost, day(c, 2026, 4, 10), c)
        #expect(cost.nextDueDate(after: day(c, 2026, 3, 11), calendar: c) == day(c, 2026, 5, 10))

        cost.configurationEffectiveDate = day(c, 2026, 6, 1)
        #expect(cost.nextDueDate(after: day(c, 2026, 3, 11), calendar: c) == day(c, 2026, 6, 10))

        // The first of the month lies before an anchor in the middle of it.
        let first = FixedCost(
            title: "F", amount: 10, schedule: .firstDayOfMonth, anchorDate: day(c, 2026, 1, 10)
        )
        #expect(first.nextDueDate(after: day(c, 2025, 6, 1), calendar: c) == day(c, 2026, 2, 1))
    }

    // MARK: Raten

    private func plan(_ c: Calendar) -> FixedCost {
        let cost = FixedCost(
            title: "Sofa", amount: 100, anchorDate: day(c, 2026, 1, 10), dayOfMonth: 10,
            automaticBooking: false
        )
        cost.installmentTotal = 450
        return cost
    }

    @Test func installmentCountsAndLastRate() throws {
        let c = zone()
        let cost = plan(c)
        let all = try #require(InstallmentSchedule(cost, transactions: [], calendar: c))
        #expect(all.upcoming.map(\.date) == [
            day(c, 2026, 1, 10), day(c, 2026, 2, 10), day(c, 2026, 3, 10),
            day(c, 2026, 4, 10), day(c, 2026, 5, 10)
        ])
        #expect(all.upcoming.map(\.amount) == [100, 100, 100, 100, 50])
        #expect(all.endDate == day(c, 2026, 5, 10))
        #expect(all.totalCount == 5)

        // A booked rate and a skipped one both leave the list; the plan runs on.
        let booked = [booking(cost, day(c, 2026, 1, 10))]
        skip(cost, day(c, 2026, 3, 10), c)
        let rest = try #require(InstallmentSchedule(cost, transactions: booked, calendar: c))
        #expect(rest.paidCount == 1)
        #expect(rest.upcoming.map(\.date) == [
            day(c, 2026, 2, 10), day(c, 2026, 4, 10), day(c, 2026, 5, 10), day(c, 2026, 6, 10)
        ])
        #expect(rest.upcoming.map(\.amount) == [100, 100, 100, 50])
        #expect(cost.nextOpenDueDate(transactions: booked, calendar: c) == day(c, 2026, 2, 10))
    }

    @Test func installmentPaidBeforeAndSpecialPayment() throws {
        let c = zone()
        let cost = plan(c)
        cost.installmentPaidBeforeAmount = 150
        cost.installmentPaidBeforeCount = 1
        let special = Transaction(title: "Sonder", amount: 100, date: day(c, 2026, 1, 20), type: .expense)
        special.fixedCostID = cost.id
        let schedule = try #require(InstallmentSchedule(cost, transactions: [special], calendar: c))
        #expect(schedule.paid == 250)
        #expect(schedule.open == 200)
        #expect(schedule.paidCount == 1)
        #expect(schedule.upcoming.map(\.amount) == [100, 100])
        let preview = try #require(InstallmentSchedule(
            cost, transactions: [special], additionalPayment: 100, calendar: c
        ))
        #expect(preview.upcoming.map(\.amount) == [100])
    }

    @Test func plannedPaymentsInARange() {
        let c = zone()
        let cost = plan(c)
        let booked = [booking(cost, day(c, 2026, 2, 10))]
        let inRange = cost.plannedPayments(
            from: day(c, 2026, 2, 1), through: day(c, 2026, 4, 30), transactions: booked, calendar: c
        )
        #expect(inRange.map(\.date) == [day(c, 2026, 3, 10), day(c, 2026, 4, 10)])

        // A fixed cost without a total lists booked dates too.
        let plain = FixedCost(title: "M", amount: 10, anchorDate: day(c, 2026, 1, 10), dayOfMonth: 10)
        let list = plain.plannedPayments(
            from: day(c, 2026, 2, 1), through: day(c, 2026, 3, 31),
            transactions: [booking(plain, day(c, 2026, 2, 10))], calendar: c
        )
        #expect(list.map(\.date) == [day(c, 2026, 2, 10), day(c, 2026, 3, 10)])
        #expect(list.map(\.amount) == [10, 10])
    }

    @Test func pausedPlanWithoutEndHasNoRates() throws {
        let c = zone()
        let cost = plan(c)
        cost.isPaused = true
        let schedule = try #require(InstallmentSchedule(cost, transactions: [], calendar: c))
        #expect(schedule.upcoming.isEmpty)
        #expect(schedule.totalCount == nil)
    }

    // MARK: Buchen

    @Test func pendingManualBookingsAcrossFrequencies() {
        let c = zone()
        let monthly = FixedCost(
            title: "M", amount: 10, anchorDate: day(c, 2026, 1, 5), dayOfMonth: 5, automaticBooking: false
        )
        let weekly = FixedCost(
            title: "W", amount: 2, frequency: .weekly, anchorDate: day(c, 2026, 2, 2), automaticBooking: false
        )
        let yearly = FixedCost(
            title: "Y", amount: 100, frequency: .yearly, anchorDate: day(c, 2025, 2, 20), dayOfMonth: 20,
            automaticBooking: false
        )
        let automatic = FixedCost(title: "A", amount: 1, anchorDate: day(c, 2026, 1, 5), dayOfMonth: 5)
        let installment = plan(c)
        skip(monthly, day(c, 2026, 2, 5), c)
        let transactions = [booking(monthly, day(c, 2026, 1, 5)), booking(installment, day(c, 2026, 1, 10))]
        let items = FixedCostScheduler.pendingManualBookings(
            fixedCosts: [monthly, weekly, yearly, automatic, installment],
            transactions: transactions, through: day(c, 2026, 3, 10), calendar: c
        )
        let summary = items.map { "\($0.fixedCost.title) \($0.dueDate.formatted(.iso8601.year().month().day())) \($0.amount)" }
        #expect(summary == [
            "Y 2025-02-20 100", "W 2026-02-02 2", "W 2026-02-09 2", "Sofa 2026-02-10 100",
            "W 2026-02-16 2", "Y 2026-02-20 100", "W 2026-02-23 2", "W 2026-03-02 2",
            "M 2026-03-05 10", "W 2026-03-09 2", "Sofa 2026-03-10 100"
        ])
    }

    @Test func automaticBookingsRunOnceAndSkipTheSkipped() throws {
        let c = zone()
        let container = try container()
        let context = container.mainContext
        let monthly = FixedCost(title: "M", amount: 10, anchorDate: day(c, 2026, 1, 5), dayOfMonth: 5)
        let weekly = FixedCost(title: "W", amount: 2, frequency: .weekly, anchorDate: day(c, 2026, 2, 2))
        let installment = plan(c)
        installment.automaticBooking = true
        skip(monthly, day(c, 2026, 2, 5), c)
        skip(installment, day(c, 2026, 2, 10), c)
        [monthly, weekly, installment].forEach(context.insert)
        try context.save()

        func run(_ through: Date) throws -> [Transaction] {
            try FixedCostScheduler.processAutomaticBookings(
                fixedCosts: [monthly, weekly, installment], savingsGoals: [],
                transactions: try context.fetch(FetchDescriptor<Transaction>()),
                modelContext: context, through: through, calendar: c
            )
            return try context.fetch(FetchDescriptor<Transaction>(sortBy: [SortDescriptor(\.date)]))
        }
        let first = try run(day(c, 2026, 3, 12))
        let titles = first.map { "\($0.title) \($0.amount)" }
        #expect(titles.filter { $0.hasPrefix("M") }.count == 2) // January and March
        #expect(titles.filter { $0.hasPrefix("W") }.count == 6)
        #expect(first.filter { $0.title == "Sofa" }.map(\.amount) == [100, 100])
        #expect(try run(day(c, 2026, 3, 12)).count == first.count)
        // Later the plan ends with the smaller rate and stops.
        let later = try run(day(c, 2026, 12, 31))
        #expect(later.filter { $0.title == "Sofa" }.map(\.amount) == [100, 100, 100, 100, 50])
    }

    @Test func historyShowsBookedPastAndNextDate() {
        let c = zone()
        let cost = FixedCost(
            title: "M", amount: 10, anchorDate: day(c, 2026, 1, 1), dayOfMonth: 1, automaticBooking: false
        )
        let history = FixedCostScheduler.history(
            for: cost, transactions: [booking(cost, day(c, 2026, 1, 1))],
            through: day(c, 2026, 3, 15), calendar: c
        )
        #expect(history.map(\.dueDate) == [
            day(c, 2026, 4, 1), day(c, 2026, 3, 1), day(c, 2026, 2, 1), day(c, 2026, 1, 1)
        ])
        #expect(history.map(\.status) == [.scheduled, .due, .due, .booked])
    }

    // MARK: Tagesbudget

    @Test func dayBudgetOpenFixedCostsOfAMonth() {
        let c = zone()
        let group = BudgetGroup(name: "G")
        let monthly = FixedCost(
            title: "M", amount: 100, anchorDate: day(c, 2026, 1, 5), dayOfMonth: 5, group: group
        )
        let weekly = FixedCost(
            title: "W", amount: 10, frequency: .weekly, anchorDate: day(c, 2026, 12, 2), group: group
        )
        let installment = plan(c)
        installment.group = group
        let skippedOne = FixedCost(
            title: "S", amount: 7, anchorDate: day(c, 2026, 1, 20), dayOfMonth: 20, group: group
        )
        skip(skippedOne, day(c, 2026, 12, 20), c)
        let bookings = [booking(monthly, day(c, 2026, 12, 5)), booking(installment, day(c, 2026, 1, 10))]
        func figures(_ month: Date, now: Date) -> DayBudget {
            DayBudget(
                month: month, now: now, limit: 1000, transactions: bookings,
                fixedCosts: [monthly, weekly, installment, skippedOne], savingsGoals: [],
                inArea: { _ in true }, calendar: c
            )
        }
        // December: M is booked, W falls on five days, S is skipped and the
        // plan ended in the spring.
        let december = figures(day(c, 2026, 12, 1), now: day(c, 2026, 12, 10))
        #expect(december.openFixed == 50)
        // A past month only counts what was booked.
        #expect(figures(day(c, 2026, 11, 1), now: day(c, 2026, 12, 10)).openFixed == 0)
        // A coming month counts every open date.
        let january = figures(day(c, 2027, 1, 1), now: day(c, 2026, 12, 10))
        // M 100, W four times 10, S 7.
        #expect(january.openFixed - 147 == 0)
    }

    // MARK: Sparen

    @Test func savingsOccurrenceDates() {
        let c = zone()
        let monthly = SavingsGoal(
            name: "S", type: .reserve, contributionAmount: 10, frequency: .monthly,
            schedule: .lastDayOfMonth, anchorDate: day(c, 2026, 1, 15)
        )
        #expect(monthly.occurrenceDates(through: day(c, 2026, 4, 30), calendar: c) == [
            day(c, 2026, 1, 31), day(c, 2026, 2, 28), day(c, 2026, 3, 31), day(c, 2026, 4, 30)
        ])
        let weekly = SavingsGoal(
            name: "W", type: .reserve, contributionAmount: 10, frequency: .weekly,
            anchorDate: day(c, 2026, 12, 1)
        )
        #expect(weekly.occurrenceDates(through: day(c, 2026, 12, 15), calendar: c) == [
            day(c, 2026, 12, 1), day(c, 2026, 12, 8), day(c, 2026, 12, 15)
        ])
        // Skipped days stay in the list: the callers filter them.
        weekly.skippedOccurrences = SkippedOccurrences.adding(day(c, 2026, 12, 8), to: "", calendar: c)
        #expect(weekly.occurrenceDates(through: day(c, 2026, 12, 15), calendar: c).count == 3)
        let yearly = SavingsGoal(
            name: "Y", type: .reserve, contributionAmount: 10, frequency: .yearly,
            anchorDate: day(c, 2025, 3, 1)
        )
        yearly.dayOfMonth = 1
        #expect(yearly.occurrenceDates(through: day(c, 2027, 3, 1), calendar: c).count == 3)
    }

    // MARK: Zeitzonen

    @Test func datesFollowTheZoneTheyAreReadIn() {
        let berlin = zone("Europe/Berlin")
        let newYork = zone("America/New_York")
        let cost = FixedCost(
            title: "W", amount: 5, frequency: .weekly, anchorDate: day(berlin, 2026, 12, 7)
        )
        // Berlin midnight is the evening before in New York; the weekday stays.
        let inBerlin = cost.occurrenceDates(through: day(berlin, 2026, 12, 21), calendar: berlin)
        #expect(inBerlin == [day(berlin, 2026, 12, 7), day(berlin, 2026, 12, 14), day(berlin, 2026, 12, 21)])
        let inNewYork = cost.occurrenceDates(through: day(newYork, 2026, 12, 21), calendar: newYork)
        #expect(inNewYork.map { OccurrenceDay.dayKey(for: $0, calendar: newYork) }
            == inBerlin.map { OccurrenceDay.dayKey(for: $0, calendar: berlin) })

        let monthly = FixedCost(
            title: "M", amount: 5, schedule: .firstDayOfMonth, anchorDate: day(berlin, 2026, 10, 1)
        )
        let monthlyNY = monthly.occurrenceDates(through: day(newYork, 2026, 12, 31), calendar: newYork)
        #expect(monthlyNY.map { OccurrenceDay.components(for: $0, calendar: newYork).month } == [10, 11, 12])
        #expect(monthlyNY.map { OccurrenceDay.components(for: $0, calendar: newYork).day } == [1, 1, 1])
    }
}
