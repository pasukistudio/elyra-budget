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
    @Test func deletingSavingsGoalKeepsTransactionsButRemovesDeadLinks() throws {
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
        let budget = Budget(name: "Sparen", group: group)
        let goal = SavingsGoal(name: "Urlaub", budget: budget, group: group)
        let contribution = SavingsContribution(amount: 40, goal: goal)
        let transaction = Transaction(
            title: "Urlaub",
            amount: 40,
            type: .expense,
            budget: budget,
            group: group
        )
        transaction.savingsGoalID = goal.id
        transaction.savingsGoalOccurrenceDate = contribution.date
        transaction.savingsContributionID = contribution.id
        contribution.transactionID = transaction.id

        context.insert(group)
        context.insert(budget)
        context.insert(goal)
        context.insert(contribution)
        context.insert(transaction)
        try context.save()

        try SavingsGoalDeletionService.detachTransactions(for: goal, modelContext: context)
        context.delete(goal)
        try context.save()

        let remainingTransactions = try context.fetch(FetchDescriptor<Transaction>())
        #expect(remainingTransactions.count == 1)
        #expect(remainingTransactions[0].savingsGoalID == nil)
        #expect(remainingTransactions[0].savingsGoalOccurrenceDate == nil)
        #expect(remainingTransactions[0].savingsContributionID == nil)
    }

    @Test func savingsGoalWithoutTargetHasNoRemainingAmount() {
        let goal = SavingsGoal(name: "Notgroschen")
        goal.contributions = [
            SavingsContribution(amount: 50, goal: goal)
        ]

        #expect(goal.savedAmount == 50)
        #expect(goal.remainingAmount == nil)
        #expect(!goal.isCompleted)
    }

    @Test func savingsGoalCalculatesProgressAgainstTarget() {
        let goal = SavingsGoal(
            name: "Urlaub",
            targetAmount: 1_000
        )
        goal.contributions = [
            SavingsContribution(amount: 250, goal: goal),
            SavingsContribution(amount: 100, goal: goal)
        ]

        #expect(goal.savedAmount == 350)
        #expect(goal.remainingAmount == 650)
        #expect(abs(goal.progress - 0.35) < 0.0001)
        #expect(!goal.isCompleted)
    }

    @Test func savingsGoalForecastUsesAutomaticMonthlyRate() {
        let calendar = Calendar(identifier: .gregorian)
        let date = calendar.date(from: DateComponents(year: 2026, month: 1, day: 10))!
        let goal = SavingsGoal(
            name: "Developer Account",
            targetAmount: 99,
            targetDate: calendar.date(from: DateComponents(year: 2026, month: 12, day: 1)),
            contributionAmount: 10,
            anchorDate: date,
            automaticBooking: true
        )

        let forecast = SavingsGoalForecast.calculate(for: goal, asOf: date, calendar: calendar)

        #expect(forecast.monthlyRate == 10)
        #expect(forecast.requiredMonthlyAmount == 9)
        #expect(forecast.estimatedCompletionDate != nil)
    }

    @Test func savingsGoalForecastUsesContributionHistoryWhenManual() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let january = calendar.date(from: DateComponents(year: 2026, month: 1, day: 10))!
        let march = calendar.date(from: DateComponents(year: 2026, month: 3, day: 10))!
        let goal = SavingsGoal(name: "Urlaub", targetAmount: 1_000)
        goal.contributions = [
            SavingsContribution(amount: 100, date: january, goal: goal),
            SavingsContribution(amount: 100, date: march, goal: goal)
        ]

        let forecast = SavingsGoalForecast.calculate(for: goal, asOf: march, calendar: calendar)

        #expect(forecast.monthlyRate == 100)
        #expect(forecast.requiredMonthlyAmount == nil)
    }

    @Test func completedSavingsGoalForecastDoesNotProduceInvalidValues() {
        let goal = SavingsGoal(name: "Erreicht", targetAmount: 100)
        goal.contributions = [SavingsContribution(amount: 125, goal: goal)]

        let forecast = SavingsGoalForecast.calculate(for: goal)

        #expect(forecast.requiredMonthlyAmount == 0)
        #expect(forecast.estimatedCompletionDate == nil)
        #expect(forecast.isOnTrack == true)
    }

    @Test func savingsGoalCalculatesHistoricalBalanceAtMonthEnd() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let january = calendar.date(from: DateComponents(year: 2026, month: 1, day: 31))!
        let february = calendar.date(from: DateComponents(year: 2026, month: 2, day: 1))!
        let goal = SavingsGoal(name: "Urlaub", targetAmount: 1_000)
        goal.contributions = [
            SavingsContribution(amount: 100, date: january, goal: goal),
            SavingsContribution(amount: 50, date: february, goal: goal)
        ]

        #expect(goal.savedAmount(asOf: january, calendar: calendar) == 100)
        #expect(goal.savedAmount(asOf: february, calendar: calendar) == 150)
    }

    @Test func savingsGoalUsesConfiguredMonthlySchedule() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let start = calendar.date(from: DateComponents(year: 2026, month: 1, day: 10))!
        let end = calendar.date(from: DateComponents(year: 2026, month: 3, day: 31))!
        let goal = SavingsGoal(
            name: "Urlaub",
            frequency: .monthly,
            schedule: .lastDayOfMonth,
            anchorDate: start
        )

        let dates = goal.occurrenceDates(through: end, calendar: calendar)

        #expect(dates.count == 3)
        #expect(calendar.component(.day, from: dates[0]) == 31)
        #expect(calendar.component(.day, from: dates[1]) == 28)
        #expect(calendar.component(.day, from: dates[2]) == 31)
    }

    @Test func savingsGoalAutomaticBookingCarriesBudgetAndPreventsDuplicates() throws {
        let container = try ModelContainer(
            for: UserSettings.self,
            BudgetGroup.self,
            BudgetGroupMonthlyAllocation.self,
            Budget.self,
            Transaction.self,
            FixedCost.self,
            SavingsGoal.self,
            SavingsContribution.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = ModelContext(container)
        let group = BudgetGroup(name: "Privat")
        let budget = Budget(name: "Sparen", group: group)
        let goal = SavingsGoal(
            name: "Notgroschen",
            contributionAmount: 100,
            frequency: .monthly,
            anchorDate: Calendar.current.startOfDay(for: .now),
            automaticBooking: true,
            budget: budget,
            group: group
        )
        context.insert(group)
        context.insert(budget)
        context.insert(goal)

        try SavingsGoalScheduler.processAutomaticBookings(
            goals: [goal],
            transactions: [],
            modelContext: context,
            through: .now
        )

        let firstTransactions = try context.fetch(FetchDescriptor<Transaction>())
        #expect(firstTransactions.count == 1)
        #expect(firstTransactions.first?.budget?.persistentModelID == budget.persistentModelID)
        #expect(firstTransactions.first?.group?.persistentModelID == group.persistentModelID)

        try SavingsGoalScheduler.processAutomaticBookings(
            goals: [goal],
            transactions: firstTransactions,
            modelContext: context,
            through: .now
        )

        let secondTransactions = try context.fetch(FetchDescriptor<Transaction>())
        #expect(secondTransactions.count == 1)
        #expect(goal.savedAmount == 100)
    }

    @Test func automaticSavingsBookingSkipsCrossGroupBudgetAssignments() throws {
        let container = try ModelContainer(
            for: BudgetGroup.self,
            Budget.self,
            Transaction.self,
            SavingsGoal.self,
            SavingsContribution.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = ModelContext(container)
        let personal = BudgetGroup(name: "Persönlich")
        let shared = BudgetGroup(name: "Gemeinsam")
        let personalBudget = Budget(name: "Sparen", group: personal)
        let goal = SavingsGoal(
            name: "Ungültige Zuordnung",
            contributionAmount: 25,
            anchorDate: Calendar.current.startOfDay(for: .now),
            automaticBooking: true,
            budget: personalBudget,
            group: shared
        )
        context.insert(personal)
        context.insert(shared)
        context.insert(personalBudget)
        context.insert(goal)

        try SavingsGoalScheduler.processAutomaticBookings(
            goals: [goal],
            transactions: [],
            modelContext: context,
            through: .now
        )

        #expect(try context.fetch(FetchDescriptor<Transaction>()).isEmpty)
    }
}
