import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    private func befunde2Container() throws -> ModelContainer {
        try ModelContainer(
            for: Schema([
                UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
                Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
                SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self
            ]),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
    }

    private var befunde2Calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private func befunde2Date(_ y: Int, _ m: Int, _ d: Int, hour: Int = 0) -> Date {
        befunde2Calendar.date(from: DateComponents(year: y, month: m, day: d, hour: hour))!
    }

    // MARK: F1/F2 Wiederkehrende Buchungen

    @Test func recurringDetectorIgnoresFixedCostAndSavingsBookings() {
        let fixedCostID = UUID()
        let goalID = UUID()
        let fixedBookings = (1...3).map { month -> Transaction in
            let transaction = Transaction(title: "Miete", amount: 800, date: befunde2Date(2026, month, 1), type: .expense)
            transaction.fixedCostID = fixedCostID
            transaction.fixedCostOccurrenceDate = transaction.date
            return transaction
        }
        let savingsBookings = (1...3).map { month -> Transaction in
            let transaction = Transaction(title: "Urlaub", amount: 50, date: befunde2Date(2026, month, 5), type: .expense)
            transaction.savingsGoalID = goalID
            transaction.savingsGoalOccurrenceDate = transaction.date
            return transaction
        }

        #expect(RecurringTransactionDetector.detect(in: fixedBookings + savingsBookings).isEmpty)
    }

    @Test func recurringDetectorSkipsExistingFixedCostTitles() {
        let transactions = (1...3).map {
            Transaction(title: "Netflix", amount: 12.99, date: befunde2Date(2026, $0, 10), type: .expense)
        }

        #expect(RecurringTransactionDetector.detect(in: transactions).count == 1)
        #expect(RecurringTransactionDetector.detect(in: transactions, existingFixedCosts: [FixedCost(title: " netflix ")]).isEmpty)
    }

    @Test func recurringDetectorRoundsAmountToCents() throws {
        let transactions = [
            Transaction(title: "Strom", amount: 10, date: befunde2Date(2026, 1, 10), type: .expense),
            Transaction(title: "Strom", amount: 10, date: befunde2Date(2026, 2, 10), type: .expense),
            Transaction(title: "Strom", amount: 10.01, date: befunde2Date(2026, 3, 10), type: .expense)
        ]

        let candidate = try #require(RecurringTransactionDetector.detect(in: transactions).first)

        #expect(candidate.amount == 10)
    }

    @Test func recurringSuggestionBecomesManualFixedCostOnSameDay() throws {
        let calendar = befunde2Calendar
        let transactions = (1...3).map {
            Transaction(title: "Fitness", amount: 30, date: befunde2Date(2026, $0, 15, hour: 14), type: .expense)
        }
        let candidate = try #require(RecurringTransactionDetector.detect(in: transactions).first)

        let fixedCost = RecurringTransactionDetector.makeFixedCost(for: candidate, calendar: calendar)

        #expect(fixedCost.automaticBooking == false)
        #expect(fixedCost.dayOfMonth == 15)
        // The March booking exists already, the fixed cost starts in April.
        #expect(fixedCost.anchorDate == befunde2Date(2026, 4, 15))
        #expect(fixedCost.occurrenceDates(through: befunde2Date(2026, 4, 14), calendar: calendar).isEmpty)
        #expect(
            fixedCost.occurrenceDates(through: befunde2Date(2026, 6, 30), calendar: calendar)
                == [befunde2Date(2026, 4, 15), befunde2Date(2026, 5, 15), befunde2Date(2026, 6, 15)]
        )
    }

    @Test func recurringSuggestionAtMonthEndKeepsLastDay() throws {
        let calendar = befunde2Calendar
        let transactions = [
            Transaction(title: "Kredit", amount: 200, date: befunde2Date(2026, 11, 30), type: .expense),
            Transaction(title: "Kredit", amount: 200, date: befunde2Date(2026, 12, 31), type: .expense)
        ]
        let candidate = try #require(RecurringTransactionDetector.detect(in: transactions).first)

        let fixedCost = RecurringTransactionDetector.makeFixedCost(for: candidate, calendar: calendar)

        #expect(
            fixedCost.occurrenceDates(through: befunde2Date(2027, 3, 31), calendar: calendar)
                == [befunde2Date(2027, 1, 31), befunde2Date(2027, 2, 28), befunde2Date(2027, 3, 31)]
        )
    }

    // MARK: F3 Fixkosten bearbeiten

    @Test func editingFixedCostKeepsOverdueOccurrencesDue() throws {
        let container = try befunde2Container()
        let context = container.mainContext
        let calendar = Calendar.autoupdatingCurrent
        let repository = SwiftDataFixedCostRepository(modelContext: context)
        let today = calendar.startOfDay(for: .now)
        let anchor = calendar.date(byAdding: .month, value: -3, to: today)!
        let draft = FixedCostDraft(
            title: "Miete", amount: 800, frequency: .monthly, schedule: .fixedDay,
            anchorDate: anchor, automaticBooking: false, reminderEnabled: false,
            isPaused: false, pauseUntil: anchor, note: "", budget: nil, group: nil
        )
        let cost = try repository.save(draft, to: nil)
        // Only the first occurrence is booked; the later ones are overdue.
        let first = try #require(cost.occurrenceDates(through: today).first)
        try repository.book(FixedCostDueItem(fixedCost: cost, dueDate: first), savingsGoals: [])
        let before = FixedCostScheduler.pendingManualBookings(
            fixedCosts: [cost], transactions: try repository.allTransactions()
        ).map(\.dueDate)
        #expect(!before.isEmpty)

        var changed = draft
        changed.amount = 850
        try repository.save(changed, to: cost)

        let after = FixedCostScheduler.pendingManualBookings(
            fixedCosts: [cost], transactions: try repository.allTransactions()
        ).map(\.dueDate)
        #expect(after == before)
        #expect(cost.nextOpenDueDate(transactions: try repository.allTransactions()) == before.first)
    }

    @Test func editingAutomaticFixedCostDoesNotBookPastAgain() throws {
        let container = try befunde2Container()
        let context = container.mainContext
        let calendar = Calendar.autoupdatingCurrent
        let repository = SwiftDataFixedCostRepository(modelContext: context)
        let today = calendar.startOfDay(for: .now)
        let anchor = calendar.date(byAdding: .month, value: -3, to: today)!
        let draft = FixedCostDraft(
            title: "Abo", amount: 10, frequency: .monthly, schedule: .fixedDay,
            anchorDate: anchor, automaticBooking: true, reminderEnabled: false,
            isPaused: false, pauseUntil: anchor, note: "", budget: nil, group: nil
        )
        let cost = try repository.save(draft, to: nil)
        try repository.processAutomaticBookings(for: cost, savingsGoals: [], transactions: [])
        let bookedBefore = try repository.allTransactions().count

        var changed = draft
        changed.amount = 12
        try repository.save(changed, to: cost)
        try repository.processAutomaticBookings(
            for: cost, savingsGoals: [], transactions: try repository.allTransactions()
        )

        #expect(try repository.allTransactions().count == bookedBefore)
        #expect(cost.configurationEffectiveDate == today)
    }

    @Test func switchingToAutomaticBookingDoesNotBookOldOpenDates() throws {
        let container = try befunde2Container()
        let context = container.mainContext
        let calendar = Calendar.autoupdatingCurrent
        let repository = SwiftDataFixedCostRepository(modelContext: context)
        let today = calendar.startOfDay(for: .now)
        let anchor = calendar.date(byAdding: .month, value: -3, to: today)!
        let draft = FixedCostDraft(
            title: "Abo", amount: 10, frequency: .monthly, schedule: .fixedDay,
            anchorDate: anchor, automaticBooking: false, reminderEnabled: false,
            isPaused: false, pauseUntil: anchor, note: "", budget: nil, group: nil
        )
        let cost = try repository.save(draft, to: nil)
        #expect(try repository.allTransactions().isEmpty)

        var automatic = draft
        automatic.automaticBooking = true
        try repository.save(automatic, to: cost)
        try repository.processAutomaticBookings(for: cost, savingsGoals: [], transactions: [])

        let past = try repository.allTransactions().filter { $0.date < today }
        #expect(past.isEmpty)
        #expect(cost.configurationEffectiveDate == today)
    }

    // MARK: F4 Sparziel-Editor

    @Test func savingsRepositoryRoundsAmountsToCents() throws {
        let container = try befunde2Container()
        let repository = SwiftDataSavingsRepository(modelContext: container.mainContext)
        let draft = SavingsGoalDraft(
            name: "Urlaub", type: .goal, iconName: "banknote", iconColorHex: "#34C759",
            targetAmount: 1_000.005, targetDate: nil, contributionAmount: 33.333,
            frequency: .monthly, schedule: .fixedDay, anchorDate: .now, automaticBooking: false,
            note: "", budget: nil, fixedCost: nil, group: nil
        )

        let goal = try repository.save(draft, to: nil)

        #expect(goal.targetAmount == Decimal(string: "1000.01"))
        #expect(goal.contributionAmount == Decimal(string: "33.33"))
    }

    // MARK: F5 Sparprognose

    @Test func manualForecastCountsCurrentMonthWithoutDeposit() {
        let calendar = befunde2Calendar
        let goal = SavingsGoal(name: "Rad", targetAmount: 300, targetDate: befunde2Date(2026, 12, 20))
        goal.contributions = [
            SavingsContribution(amount: 100, date: befunde2Date(2026, 10, 10), goal: goal),
            SavingsContribution(amount: 100, date: befunde2Date(2026, 11, 10), goal: goal)
        ]

        let forecast = SavingsGoalForecast.calculate(for: goal, asOf: befunde2Date(2026, 12, 4), calendar: calendar)

        #expect(forecast.estimatedCompletionDate == befunde2Date(2026, 12, 1))
        #expect(forecast.isOnTrack == true)
        #expect(forecast.explanation == nil)
    }

    @Test func manualForecastSkipsCurrentMonthAfterDeposit() {
        let calendar = befunde2Calendar
        let goal = SavingsGoal(name: "Rad", targetAmount: 300, targetDate: befunde2Date(2026, 12, 20))
        goal.contributions = [
            SavingsContribution(amount: 100, date: befunde2Date(2026, 10, 10), goal: goal),
            SavingsContribution(amount: 100, date: befunde2Date(2026, 12, 1), goal: goal)
        ]

        let forecast = SavingsGoalForecast.calculate(for: goal, asOf: befunde2Date(2026, 12, 4), calendar: calendar)

        #expect(forecast.estimatedCompletionDate == befunde2Date(2027, 1, 1))
        #expect(forecast.isOnTrack == false)
    }

    @Test func automaticForecastUsesInstallmentDates() {
        let calendar = befunde2Calendar
        let goal = SavingsGoal(
            name: "Laptop", targetAmount: 150, targetDate: befunde2Date(2027, 1, 20),
            contributionAmount: 50, anchorDate: befunde2Date(2026, 11, 15), automaticBooking: true
        )
        goal.dayOfMonth = 15
        goal.contributions = [
            SavingsContribution(
                amount: 50, date: befunde2Date(2026, 11, 15), automatic: true,
                occurrenceDate: befunde2Date(2026, 11, 15), goal: goal
            )
        ]

        let forecast = SavingsGoalForecast.calculate(for: goal, asOf: befunde2Date(2026, 12, 4), calendar: calendar)

        // Installments on 15 Dec and 15 Jan complete the goal.
        #expect(forecast.estimatedCompletionDate == befunde2Date(2027, 1, 15))
        #expect(forecast.isOnTrack == true)

        goal.targetDate = befunde2Date(2027, 1, 10)
        let late = SavingsGoalForecast.calculate(for: goal, asOf: befunde2Date(2026, 12, 4), calendar: calendar)
        #expect(late.isOnTrack == false)
    }

    @Test func automaticForecastIgnoresBookedAndSkippedInstallments() {
        let calendar = befunde2Calendar
        let goal = SavingsGoal(
            name: "Laptop", targetAmount: 100, targetDate: nil,
            contributionAmount: 50, anchorDate: befunde2Date(2026, 12, 4), automaticBooking: true
        )
        goal.dayOfMonth = 4
        // Today's installment is booked already, the January one is skipped.
        goal.contributions = [
            SavingsContribution(
                amount: 50, date: befunde2Date(2026, 12, 4), automatic: true,
                occurrenceDate: befunde2Date(2026, 12, 4), goal: goal
            )
        ]
        goal.skippedOccurrences = SkippedOccurrences.adding(
            befunde2Date(2027, 1, 4), to: "", calendar: calendar
        )

        let forecast = SavingsGoalForecast.calculate(for: goal, asOf: befunde2Date(2026, 12, 4), calendar: calendar)

        #expect(forecast.estimatedCompletionDate == befunde2Date(2027, 2, 4))
    }
}
