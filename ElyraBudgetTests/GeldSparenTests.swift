import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

/// Fixed costs paid from savings goals, and bookings read in another zone
/// (#485, #486, #487, #492, #503, #504, #505).
@MainActor
struct GeldSparenTests {
    private func container() throws -> ModelContainer {
        try ModelContainer(
            for: Schema([
                UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
                Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
                SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self
            ]),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
    }

    private func calendar(_ identifier: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: identifier)!
        return calendar
    }

    private func day(_ calendar: Calendar, _ y: Int, _ m: Int, _ d: Int, _ h: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    // MARK: #485 Zeitzone

    /// Rent and a savings rate booked by themselves in Berlin on 1 November.
    private func bookedInBerlin(_ context: ModelContext, synced: Calendar? = nil) throws -> [Transaction] {
        let berlin = calendar("Europe/Berlin")
        let first = day(berlin, 2026, 11, 1)
        let cost = FixedCost(title: "Miete", amount: 800, schedule: .firstDayOfMonth, anchorDate: first)
        let goal = SavingsGoal(
            name: "Urlaub", type: .reserve, contributionAmount: 50, schedule: .firstDayOfMonth,
            anchorDate: first, automaticBooking: true
        )
        context.insert(cost)
        context.insert(goal)
        let today = day(berlin, 2026, 11, 5)
        try FixedCostScheduler.processAutomaticBookings(
            fixedCosts: [cost], savingsGoals: [], transactions: [], modelContext: context,
            through: today, calendar: berlin
        )
        try SavingsGoalScheduler.processAutomaticBookings(
            goals: [goal], transactions: [], modelContext: context, through: today, calendar: berlin
        )
        let bookings = try context.fetch(FetchDescriptor<Transaction>())
        // Another device gets the occurrence as a day, in its own zone.
        if let synced {
            for booking in bookings {
                if booking.fixedCostOccurrenceDate != nil { booking.fixedCostOccurrenceDate = day(synced, 2026, 11, 1) }
                if booking.savingsGoalOccurrenceDate != nil { booking.savingsGoalOccurrenceDate = day(synced, 2026, 11, 1) }
            }
        }
        return bookings
    }

    @Test(arguments: ["Europe/London", "America/New_York", "Asia/Tokyo"], [true, false])
    func automaticBookingStaysInItsMonth(zone: String, synced: Bool) throws {
        let container = try container()
        let here = calendar(zone)
        let bookings = try bookedInBerlin(container.mainContext, synced: synced ? here : nil)
        try #require(bookings.count == 2)
        let october = day(here, 2026, 10, 15)
        let november = day(here, 2026, 11, 15)

        #expect(TransactionListFilter(month: october).apply(to: bookings, calendar: here).isEmpty)
        #expect(TransactionListFilter(month: november, day: day(here, 2026, 11, 1)).apply(to: bookings, calendar: here).count == 2)
        #expect(TransactionDayGroup.groups(of: bookings, calendar: here).map(\.date) == [day(here, 2026, 11, 1)])
        #expect(
            AnalyticsMonth.history(transactions: bookings, endingAt: november, count: 2, calendar: here).map(\.spent)
                == [0, 850]
        )
        let days = DayBudget(
            month: november, now: november, limit: 1000, transactions: bookings,
            fixedCosts: [], savingsGoals: [], inArea: { _ in true }, calendar: here
        )
        #expect(days.day(1).fixed == 800)
        #expect(days.day(1).saving == 50)
    }

    @Test func dayChosenByHandIsKept() throws {
        let container = try container()
        let here = calendar("Europe/Berlin")
        let booking = Transaction(title: "Miete", amount: 800, date: day(here, 2026, 10, 31, 20))
        container.mainContext.insert(booking)
        let october = TransactionListFilter(month: day(here, 2026, 10, 15))

        #expect(october.apply(to: [booking], calendar: here).count == 1)
        booking.fixedCostID = UUID()
        booking.fixedCostOccurrenceDate = day(here, 2026, 10, 28)
        #expect(october.apply(to: [booking], calendar: here).count == 1)
    }

    /// A booking moved to a day here is read on that day in other zones too,
    /// also next to its occurrence and at the edge of a month.
    @Test(arguments: [-9, -1, 0, 1, 9])
    func movedBookingKeepsItsDayInOtherZones(hours: Int) throws {
        let container = try container()
        let context = container.mainContext
        let here = Calendar.current
        let due = day(here, 2026, 11, 1)
        let booking = Transaction(title: "Miete", amount: 800, date: due)
        booking.fixedCostID = UUID()
        booking.fixedCostOccurrenceDate = due
        context.insert(booking)
        var there = here
        there.timeZone = try #require(TimeZone(secondsFromGMT: here.timeZone.secondsFromGMT(for: due) + hours * 3600))
        func move(to date: Date) throws -> DateComponents {
            try SwiftDataTransactionRepository(modelContext: context).update(
                booking,
                with: TransactionDraft(
                    title: "Miete", amount: 800, date: date, note: "", type: .expense, budget: nil, group: nil
                ),
                roundUp: RoundUpContext(savingsGoals: [], contributions: [])
            )
            return there.dateComponents([.month, .day], from: booking.localDate(in: there))
        }

        #expect(try move(to: due) == DateComponents(month: 11, day: 1))
        #expect(booking.date == due, "saved without another day, nothing changes")
        #expect(try move(to: day(here, 2026, 10, 31)) == DateComponents(month: 10, day: 31))
        #expect(try move(to: day(here, 2026, 12, 1)) == DateComponents(month: 12, day: 1))
        #expect(try move(to: day(here, 2026, 11, 1)) == DateComponents(month: 11, day: 1))
        #expect(booking.fixedCostOccurrenceDate == due)
    }

    /// Noon to the second is a full hour in the zones east of it, which reads
    /// as a midnight. That is why a chosen day is stored a second later.
    @Test func dayBeforeTheOccurrenceIsNotStoredAsNoon() {
        let london = calendar("Europe/London")
        let berlin = calendar("Europe/Berlin")
        let due = day(berlin, 2026, 11, 1)
        let dueInLondon = day(london, 2026, 11, 1)
        let stored = OccurrenceDay.storedDate(
            choosing: day(london, 2026, 10, 31, 12), insteadOf: dueInLondon,
            occurrence: dueInLondon, calendar: london
        )
        func read(_ date: Date) -> Date {
            berlin.startOfDay(for: OccurrenceDay.bookingDate(date, occurrence: due, calendar: berlin))
        }
        #expect(stored == day(london, 2026, 10, 31, 12).addingTimeInterval(1))
        #expect(read(stored) == day(berlin, 2026, 10, 31))
    }

    // MARK: #492 Monatsende

    @Test func bookingAtMidnightOfTheFirstDoesNotCountForTheMonthBefore() throws {
        let container = try container()
        let here = calendar("Europe/Berlin")
        let budget = Budget(name: "Reise", limit: 100)
        budget.isArchived = true
        budget.archivedAt = day(here, 2026, 8, 31)
        let booking = Transaction(title: "Zug", amount: 10, date: day(here, 2026, 11, 1), budget: budget)
        container.mainContext.insert(budget)
        container.mainContext.insert(booking)

        #expect(!budget.countsTowardsLimit(in: day(here, 2026, 10, 1), calendar: here))
        #expect(budget.countsTowardsLimit(in: day(here, 2026, 11, 1), calendar: here))
        // The first of the next month is not a day of the month looked at.
        #expect(
            DayBudget.bookingDate(inMonth: day(here, 2026, 10, 1), now: day(here, 2026, 11, 1), calendar: here)
                == day(here, 2026, 10, 31)
        )
    }

    // MARK: Fixkosten aus dem Sparziel

    private struct Covered {
        let cost: FixedCost
        let goal: SavingsGoal
        let due: Date
    }

    /// A manual fixed cost of 100 due last month, a goal with 100 saved for it.
    private func covered(_ context: ModelContext) throws -> Covered {
        let calendar = Calendar.autoupdatingCurrent
        let month = calendar.dateInterval(of: .month, for: .now)!.start
        let due = calendar.date(byAdding: .month, value: -1, to: month)!
        let cost = FixedCost(
            title: "Strom", amount: 100, frequency: .yearly, schedule: .firstDayOfMonth,
            anchorDate: due, automaticBooking: false
        )
        let goal = SavingsGoal(name: "Strom", targetAmount: 500, fixedCost: cost)
        context.insert(cost)
        context.insert(goal)
        context.insert(SavingsContribution(
            amount: 100, date: calendar.date(byAdding: .month, value: -1, to: due)!, goal: goal
        ))
        try context.save()
        return Covered(cost: cost, goal: goal, due: due)
    }

    private func pending(_ item: Covered, _ context: ModelContext) throws -> [Date] {
        FixedCostScheduler.pendingManualBookings(
            fixedCosts: [item.cost], transactions: try context.fetch(FetchDescriptor<Transaction>())
        ).map(\.dueDate)
    }

    // #486
    @Test func movingABookingPaidFromTheGoalDoesNotMakeItDueAgain() throws {
        let container = try container()
        let context = container.mainContext
        let item = try covered(context)
        try FixedCostScheduler.book(
            fixedCost: item.cost, dueDate: item.due, savingsGoals: [item.goal], modelContext: context
        )
        let booking = try #require(context.fetch(FetchDescriptor<Transaction>()).first)
        #expect(booking.savingsGoalCoveredAmount == 100)
        #expect(try pending(item, context).isEmpty)

        let moved = item.due.addingTimeInterval(3 * 86_400)
        try SwiftDataTransactionRepository(modelContext: context).update(
            booking,
            with: TransactionDraft(
                title: booking.title, amount: 100, date: moved, note: "", type: .expense,
                budget: nil, group: nil
            ),
            roundUp: RoundUpContext(
                savingsGoals: [item.goal], contributions: try context.fetch(FetchDescriptor<SavingsContribution>())
            )
        )

        let stored = moved.addingTimeInterval(12 * 3_600 + 1)
        #expect(booking.date == stored)
        #expect(try pending(item, context).isEmpty)
        let redemption = try #require(item.goal.contributions?.first { $0.amount < 0 })
        #expect(redemption.date == stored)
        #expect(redemption.occurrenceDate == item.due)
        #expect(item.goal.savedAmount == 0)
    }

    // #487
    @Test func bookingLateAfterAPayoutDoesNotOverdrawTheGoal() throws {
        let container = try container()
        let context = container.mainContext
        let item = try covered(context)
        context.insert(SavingsContribution(amount: -70, date: .now, goal: item.goal))
        try context.save()

        let days = DayBudget(
            month: item.due, now: item.due, limit: 1000, transactions: [], fixedCosts: [item.cost],
            savingsGoals: [item.goal], inArea: { _ in true }
        )
        #expect(days.openFixed == 70)

        try FixedCostScheduler.book(
            fixedCost: item.cost, dueDate: item.due, savingsGoals: [item.goal], modelContext: context
        )
        let booking = try #require(context.fetch(FetchDescriptor<Transaction>()).first)
        #expect(booking.savingsGoalCoveredAmount == 30)
        #expect(item.goal.savedAmount == 0)
    }

    // #503
    @Test func openFixedCostOfAnEndedBudgetCountsLikeItsBooking() throws {
        let container = try container()
        let context = container.mainContext
        let calendar = Calendar.autoupdatingCurrent
        let month = calendar.dateInterval(of: .month, for: .now)!.start
        let budget = Budget(name: "Wohnen", includesFixedCosts: false)
        let cost = FixedCost(
            title: "Miete", amount: 800, schedule: .firstDayOfMonth, anchorDate: month,
            automaticBooking: false, budget: budget
        )
        context.insert(budget)
        context.insert(cost)
        func reserved() throws -> Decimal {
            DayBudget(
                month: month, limit: 1000, transactions: try context.fetch(FetchDescriptor<Transaction>()),
                fixedCosts: [cost], savingsGoals: [], inArea: { _ in true }
            ).reserved
        }
        #expect(try reserved() == 0)

        budget.isArchived = true
        let open = try reserved()
        try FixedCostScheduler.book(fixedCost: cost, dueDate: month, savingsGoals: [], modelContext: context)
        #expect(open == 800)
        #expect(try reserved() == open)
    }

    // #504
    @Test func recommendedAmountReachesTheTargetInTime() throws {
        let here = calendar("Europe/Berlin")
        let cost = FixedCost(
            title: "Versicherung", amount: 100, frequency: .yearly, schedule: .firstDayOfMonth,
            anchorDate: day(here, 2026, 4, 1)
        )
        #expect(recommendedSavingsContribution(for: cost, now: day(here, 2026, 1, 10), calendar: here) == Decimal(string: "33.34"))
        let goal = SavingsGoal(name: "Versicherung", targetAmount: 100, targetDate: day(here, 2026, 4, 1))
        #expect(
            SavingsGoalForecast.calculate(for: goal, asOf: day(here, 2026, 1, 10), calendar: here)
                .requiredMonthlyAmount == Decimal(string: "33.34")
        )
        cost.amount = 90
        #expect(recommendedSavingsContribution(for: cost, now: day(here, 2026, 1, 10), calendar: here) == 30)
    }

    // #505
    @Test func forecastKnowsBookedDatesInAnotherZone() throws {
        let container = try container()
        let context = container.mainContext
        let berlin = calendar("Europe/Berlin")
        let london = calendar("Europe/London")
        let first = day(berlin, 2026, 11, 1)
        let goal = SavingsGoal(
            name: "Urlaub", targetAmount: 100, contributionAmount: 50, schedule: .firstDayOfMonth,
            anchorDate: first, automaticBooking: true
        )
        context.insert(goal)
        try SavingsGoalScheduler.processAutomaticBookings(
            goals: [goal], transactions: [], modelContext: context, through: first, calendar: berlin
        )
        #expect(goal.savedAmount == 50)

        let forecast = SavingsGoalForecast.calculate(for: goal, asOf: day(london, 2026, 11, 1, 9), calendar: london)
        #expect(forecast.estimatedCompletionDate == day(london, 2026, 12, 1))
    }
}
