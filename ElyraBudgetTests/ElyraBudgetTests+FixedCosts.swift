//
//  ElyraBudgetTests.swift
//  ElyraBudgetTests
//
//  Created by Pascal Smigielski on 04.08.26.
//

import Foundation
import CloudKit
import CoreData
import SwiftData
import Testing
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    @Test func fixedCostsCanBeExcludedFromBudgetCalculations() {
        let budget = Budget(limit: 100, includesFixedCosts: false)
        let variableExpense = Transaction(amount: 30, type: .expense, budget: budget)
        let fixedCostExpense = Transaction(amount: 50, type: .expense, budget: budget)
        fixedCostExpense.fixedCostID = UUID()
        budget.transactions = [variableExpense, fixedCostExpense]

        #expect(budget.spentAmount(in: Date()) == 30)
    }

    @Test func fixedCostCalculatesMonthlyEquivalent() {
        let yearly = FixedCost(amount: 120, frequency: .yearly)
        let quarterly = FixedCost(amount: 90, frequency: .quarterly)

        #expect(yearly.monthlyEquivalent == 10)
        #expect(quarterly.monthlyEquivalent == 30)
    }

    @Test func fixedCostUsesLastDayForShortMonths() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let january = calendar.date(from: DateComponents(year: 2026, month: 1, day: 31))!
        let february = calendar.date(from: DateComponents(year: 2026, month: 2, day: 28))!
        let fixedCost = FixedCost(
            amount: 10,
            frequency: .monthly,
            schedule: .lastDayOfMonth,
            anchorDate: january
        )

        #expect(fixedCost.occurrenceDates(through: february, calendar: calendar).count == 2)
    }

    @Test func fixedCostSupportsDailyAndWeeklyRecurrence() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let start = calendar.date(from: DateComponents(year: 2026, month: 8, day: 1))!
        let end = calendar.date(from: DateComponents(year: 2026, month: 8, day: 15))!

        let daily = FixedCost(amount: 5, frequency: .daily, anchorDate: start)
        let weekly = FixedCost(amount: 10, frequency: .weekly, anchorDate: start)

        #expect(daily.occurrenceDates(through: end, calendar: calendar).count == 15)
        #expect(weekly.occurrenceDates(through: end, calendar: calendar).count == 3)
    }

    @Test func fixedCostSupportsQuarterlyHalfYearlyAndYearlyRecurrence() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let start = calendar.date(from: DateComponents(year: 2026, month: 1, day: 15))!
        let end = calendar.date(from: DateComponents(year: 2027, month: 1, day: 15))!

        let quarterly = FixedCost(amount: 90, frequency: .quarterly, anchorDate: start)
        let halfYearly = FixedCost(amount: 120, frequency: .halfYearly, anchorDate: start)
        let yearly = FixedCost(amount: 240, frequency: .yearly, anchorDate: start)

        #expect(quarterly.occurrenceDates(through: end, calendar: calendar).count == 4)
        #expect(halfYearly.occurrenceDates(through: end, calendar: calendar).count == 2)
        #expect(yearly.occurrenceDates(through: end, calendar: calendar).count == 1)
    }

    @Test func fixedCostSupportsFirstAndMiddleOfMonthSchedules() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let start = calendar.date(from: DateComponents(year: 2026, month: 8, day: 20))!
        let end = calendar.date(from: DateComponents(year: 2026, month: 10, day: 31))!

        let firstDay = FixedCost(
            amount: 10,
            frequency: .monthly,
            schedule: .firstDayOfMonth,
            anchorDate: start
        )
        let middleDay = FixedCost(
            amount: 10,
            frequency: .monthly,
            schedule: .middleOfMonth,
            anchorDate: start
        )

        let firstDates = firstDay.occurrenceDates(through: end, calendar: calendar)
        let middleDates = middleDay.occurrenceDates(through: end, calendar: calendar)
        #expect(firstDates.count == 2)
        #expect(middleDates.count == 2)
        #expect(firstDates.allSatisfy { calendar.component(.day, from: $0) == 1 })
        #expect(middleDates.allSatisfy { calendar.component(.day, from: $0) == 15 })
    }

    @Test func pausedFixedCostSkipsOccurrencesUntilPauseEnds() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let start = calendar.date(from: DateComponents(year: 2026, month: 8, day: 1))!
        let pauseUntil = calendar.date(from: DateComponents(year: 2026, month: 8, day: 20))!
        let end = calendar.date(from: DateComponents(year: 2026, month: 10, day: 1))!
        let fixedCost = FixedCost(
            amount: 10,
            frequency: .monthly,
            anchorDate: start
        )
        fixedCost.isPaused = true
        fixedCost.pauseUntil = pauseUntil

        let dates = fixedCost.occurrenceDates(through: end, calendar: calendar)
        #expect(dates.count == 2)
        #expect(calendar.component(.month, from: dates[0]) == 9)
        #expect(calendar.component(.month, from: dates[1]) == 10)
    }

    @Test func fixedCostAutomaticBookingPreservesBudgetAndPreventsDuplicates() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let date = calendar.date(from: DateComponents(year: 2026, month: 8, day: 1))!
        let container = try ModelContainer(
            for: BudgetGroup.self,
            Budget.self,
            Transaction.self,
            FixedCost.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = ModelContext(container)
        let group = BudgetGroup(name: "Persönlich")
        let budget = Budget(name: "Versicherung", group: group)
        let fixedCost = FixedCost(
            title: "Hausrat",
            amount: 25,
            frequency: .monthly,
            anchorDate: date,
            automaticBooking: true,
            budget: budget,
            group: group
        )
        context.insert(group)
        context.insert(budget)
        context.insert(fixedCost)

        try FixedCostScheduler.processAutomaticBookings(
            fixedCosts: [fixedCost],
            savingsGoals: [],
            transactions: [],
            modelContext: context,
            through: date,
            calendar: calendar
        )
        let firstTransactions = try context.fetch(FetchDescriptor<Transaction>())
        #expect(firstTransactions.count == 1)
        #expect(firstTransactions.first?.budget?.persistentModelID == budget.persistentModelID)
        #expect(firstTransactions.first?.group?.persistentModelID == group.persistentModelID)

        try FixedCostScheduler.processAutomaticBookings(
            fixedCosts: [fixedCost],
            savingsGoals: [],
            transactions: firstTransactions,
            modelContext: context,
            through: date,
            calendar: calendar
        )
        #expect(try context.fetch(FetchDescriptor<Transaction>()).count == 1)
    }

    @Test func fixedCostChangesApplyOnlyToFutureOccurrences() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let january = calendar.date(from: DateComponents(year: 2026, month: 1, day: 1))!
        let august = calendar.date(from: DateComponents(year: 2026, month: 8, day: 1))!
        let december = calendar.date(from: DateComponents(year: 2026, month: 12, day: 31))!
        let fixedCost = FixedCost(
            amount: 25,
            frequency: .monthly,
            anchorDate: january
        )
        fixedCost.configurationEffectiveDate = august

        let dates = fixedCost.occurrenceDates(through: december, calendar: calendar)

        #expect(dates.count == 5)
        #expect(dates.first == august)
        #expect(dates.last == calendar.date(from: DateComponents(year: 2026, month: 12, day: 1))!)
    }

    @Test func fixedCostHistoryDistinguishesBookedDueAndScheduledOccurrences() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let start = calendar.date(from: DateComponents(year: 2026, month: 8, day: 1))!
        let today = calendar.date(from: DateComponents(year: 2026, month: 8, day: 10))!
        let fixedCost = FixedCost(
            title: "Hausrat",
            amount: 25,
            frequency: .monthly,
            anchorDate: start,
            automaticBooking: false
        )
        let transaction = Transaction(title: "Hausrat", amount: 25, date: start, type: .expense)
        transaction.fixedCostID = fixedCost.id
        transaction.fixedCostOccurrenceDate = start
        transaction.fixedCostBookingAutomatic = false

        let history = FixedCostScheduler.history(
            for: fixedCost,
            transactions: [transaction],
            through: today,
            calendar: calendar
        )

        #expect(history.count == 2)
        #expect(history.first?.status == .scheduled)
        #expect(history.last?.status == .booked)
        #expect(history.last?.transaction?.fixedCostBookingAutomatic == false)
    }

    @Test func manualFixedCostProducesPendingBooking() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let date = calendar.date(from: DateComponents(year: 2026, month: 8, day: 1))!
        let fixedCost = FixedCost(
            title: "Hausrat",
            amount: 25,
            frequency: .monthly,
            anchorDate: date,
            automaticBooking: false
        )

        let pending = FixedCostScheduler.pendingManualBookings(
            fixedCosts: [fixedCost],
            transactions: [],
            through: date,
            calendar: calendar
        )

        #expect(pending.count == 1)
        #expect(pending.first?.fixedCost.id == fixedCost.id)
        #expect(pending.first?.dueDate == date)
    }

    @Test @MainActor func manualFixedCostBookingDoesNotCreateDuplicates() throws {
        let container = try ModelContainer(
            for: BudgetGroup.self,
            Budget.self,
            Transaction.self,
            FixedCost.self,
            SavingsGoal.self,
            SavingsContribution.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = ModelContext(container)
        let group = BudgetGroup(name: "Persönlich")
        let fixedCost = FixedCost(
            title: "Internet",
            amount: 45,
            anchorDate: .now,
            automaticBooking: false,
            group: group
        )
        context.insert(group)
        context.insert(fixedCost)
        try context.save()

        try FixedCostScheduler.book(
            fixedCost: fixedCost,
            dueDate: fixedCost.anchorDate,
            savingsGoals: [],
            modelContext: context
        )
        try FixedCostScheduler.book(
            fixedCost: fixedCost,
            dueDate: fixedCost.anchorDate,
            savingsGoals: [],
            modelContext: context
        )

        let bookings = try context.fetch(FetchDescriptor<Transaction>())
        #expect(bookings.count == 1)
    }

    @Test @MainActor func roundUpRepairCreatesOnlyOneReservePerGroup() throws {
        let container = try ModelContainer(
            for: BudgetGroup.self,
            Budget.self,
            Transaction.self,
            FixedCost.self,
            SavingsGoal.self,
            SavingsContribution.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = ModelContext(container)
        let group = BudgetGroup(name: "Persönlich")
        group.roundUpTransactionsEnabled = true
        let first = Transaction(title: "Kaffee", amount: 2.40, group: group)
        let second = Transaction(title: "Bäcker", amount: 3.60, group: group)
        // The repair only keeps bookings in line that were rounded before;
        // here their difference got lost, e.g. in an older sync.
        first.roundUpOriginalAmount = 2.40
        second.roundUpOriginalAmount = 3.60
        context.insert(group)
        context.insert(first)
        context.insert(second)
        try context.save()

        try TransactionRoundUpService.applyAllIfNeeded(
            transactions: [first, second],
            groups: [group],
            savingsGoals: [],
            contributions: [],
            modelContext: context
        )

        let reserves = try context.fetch(FetchDescriptor<SavingsGoal>())
        let contributions = try context.fetch(FetchDescriptor<SavingsContribution>())
        #expect(reserves.count == 1)
        #expect(reserves.first?.id == group.roundUpReserveID)
        #expect(contributions.count == 2)
        #expect(first.amount == 3)
        #expect(second.amount == 4)
    }

    @Test func fixedCostReminderIsScheduledAtNineOnFutureDueDate() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let dueDate = calendar.date(from: DateComponents(year: 2026, month: 8, day: 20))!
        let now = calendar.date(from: DateComponents(year: 2026, month: 8, day: 10, hour: 12))!

        let reminderDate = FixedCostNotificationScheduler.reminderDate(
            for: dueDate,
            now: now,
            calendar: calendar
        )

        #expect(reminderDate == calendar.date(from: DateComponents(year: 2026, month: 8, day: 20, hour: 9)))
    }

    @Test func fixedCostReminderSkipsDueDateAfterReminderTime() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let dueDate = calendar.date(from: DateComponents(year: 2026, month: 8, day: 20))!
        let now = calendar.date(from: DateComponents(year: 2026, month: 8, day: 20, hour: 10))!

        #expect(
            FixedCostNotificationScheduler.reminderDate(
                for: dueDate,
                now: now,
                calendar: calendar
            ) == nil
        )
    }

    @Test func savingsGoalCanReferenceFixedCost() throws {
        let container = try ModelContainer(
            for: FixedCost.self,
            SavingsGoal.self,
            SavingsContribution.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = ModelContext(container)
        let fixedCost = FixedCost(
            title: "Apple Developer Account",
            amount: 99,
            frequency: .yearly
        )
        let goal = SavingsGoal(
            name: "Apple Developer Account",
            targetAmount: 99,
            fixedCost: fixedCost
        )
        context.insert(fixedCost)
        context.insert(goal)
        try context.save()

        let storedGoal = try context.fetch(FetchDescriptor<SavingsGoal>()).first
        #expect(storedGoal?.fixedCost?.persistentModelID == fixedCost.persistentModelID)
        #expect(fixedCost.savingsGoals?.contains { $0.persistentModelID == goal.persistentModelID } == true)
    }
}
