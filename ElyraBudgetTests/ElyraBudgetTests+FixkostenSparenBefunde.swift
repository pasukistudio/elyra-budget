import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    private func befundeContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema([
                UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
                Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
                SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self
            ]),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
    }

    private var befundeCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private func befundeDate(_ y: Int, _ m: Int, _ d: Int) -> Date {
        befundeCalendar.date(from: DateComponents(year: y, month: m, day: d))!
    }

    private func befundeBooking(_ cost: FixedCost, _ date: Date) -> Transaction {
        let transaction = Transaction(title: cost.title, amount: cost.amount, date: date, type: .expense)
        transaction.fixedCostID = cost.id
        transaction.fixedCostOccurrenceDate = date
        return transaction
    }

    @Test func nextOpenDueDateSkipsBookedOccurrences() {
        let cost = FixedCost(
            title: "Strom", amount: 50, anchorDate: befundeDate(2026, 1, 5), dayOfMonth: 5,
            automaticBooking: false
        )
        let transactions = (1...3).map { befundeBooking(cost, befundeDate(2026, $0, 5)) }

        #expect(cost.nextOpenDueDate(transactions: transactions, calendar: befundeCalendar) == befundeDate(2026, 4, 5))
    }

    @Test func nextOpenDueDateReturnsUnbookedPastOccurrence() {
        let cost = FixedCost(
            title: "Miete", amount: 800, anchorDate: befundeDate(2026, 1, 1), dayOfMonth: 1,
            automaticBooking: false
        )
        let january = befundeBooking(cost, befundeDate(2026, 1, 1))

        // Februar ist unbucht und damit der nächste offene (überfällige) Termin.
        #expect(cost.nextOpenDueDate(transactions: [january], calendar: befundeCalendar) == befundeDate(2026, 2, 1))
    }

    @Test func nextOpenDueDateIgnoresSkippedOccurrence() {
        let calendar = befundeCalendar
        let cost = FixedCost(
            title: "Abo", amount: 10, anchorDate: befundeDate(2026, 1, 1), dayOfMonth: 1,
            automaticBooking: false
        )
        cost.skippedOccurrences = SkippedOccurrences.adding(
            befundeDate(2026, 1, 1), to: cost.skippedOccurrences, calendar: calendar
        )

        #expect(cost.nextOpenDueDate(transactions: [], calendar: calendar) == befundeDate(2026, 2, 1))
    }

    @Test func expiredPauseCountsAsActive() {
        let calendar = befundeCalendar
        let cost = FixedCost(title: "Abo", amount: 10, anchorDate: befundeDate(2026, 1, 1), dayOfMonth: 1)
        cost.isPaused = true
        cost.pauseUntil = befundeDate(2026, 2, 15)

        #expect(cost.isCurrentlyPaused(on: befundeDate(2026, 2, 10), calendar: calendar))
        #expect(!cost.isCurrentlyPaused(on: befundeDate(2026, 2, 16), calendar: calendar))
        // Termine bis zum Pausenende entfallen, danach wird wieder gebucht.
        let dates = cost.occurrenceDates(through: befundeDate(2026, 4, 1), calendar: calendar)
        #expect(dates == [befundeDate(2026, 3, 1), befundeDate(2026, 4, 1)])
    }

    @Test func automaticSavingsStopAtTargetAndShortenLastInstallment() throws {
        let container = try befundeContainer()
        let context = container.mainContext
        let goal = SavingsGoal(
            name: "Urlaub", targetAmount: 250, contributionAmount: 100,
            anchorDate: befundeDate(2026, 1, 1), automaticBooking: true
        )
        context.insert(goal)

        try SavingsGoalScheduler.processAutomaticBookings(
            goals: [goal], transactions: [], modelContext: context,
            through: befundeDate(2026, 8, 1), calendar: befundeCalendar
        )

        let amounts = try context.fetch(FetchDescriptor<SavingsContribution>(sortBy: [SortDescriptor(\.date)]))
            .map(\.amount)
        #expect(amounts == [100, 100, 50])
        #expect(try context.fetch(FetchDescriptor<Transaction>()).count == 3)
        #expect(goal.isCompleted)
    }

    @Test func savingsPlanChangeContinuesFromTodayWithoutBackdating() throws {
        let calendar = Calendar.current
        let container = try befundeContainer()
        let context = container.mainContext
        let today = calendar.startOfDay(for: .now)
        let start = calendar.date(byAdding: .month, value: -6, to: today)!
        let goal = SavingsGoal(
            name: "Rücklage", contributionAmount: 20, frequency: .monthly,
            anchorDate: start, automaticBooking: true
        )
        context.insert(goal)
        let repository = SwiftDataSavingsRepository(modelContext: context, calendar: calendar)
        let draft = SavingsGoalDraft(
            name: goal.name, type: .reserve, iconName: goal.iconName, iconColorHex: goal.iconColorHex,
            targetAmount: nil, targetDate: nil, contributionAmount: 20, frequency: .weekly,
            schedule: .fixedDay, anchorDate: start, automaticBooking: true, note: "",
            budget: nil, fixedCost: nil, group: nil
        )

        try repository.save(draft, to: goal)
        try repository.processAutomaticBookings(for: goal, transactions: [])

        let dates = try context.fetch(FetchDescriptor<SavingsContribution>()).map(\.date)
        #expect(goal.anchorDate >= today)
        #expect(dates.allSatisfy { $0 >= today })
        #expect(dates.count <= 1)
    }

    @Test func restoringArchivedGoalDoesNotBackfill() throws {
        let calendar = Calendar.current
        let container = try befundeContainer()
        let context = container.mainContext
        let today = calendar.startOfDay(for: .now)
        let start = calendar.date(byAdding: .month, value: -6, to: today)!
        let goal = SavingsGoal(
            name: "Rücklage", contributionAmount: 20, anchorDate: start, automaticBooking: true
        )
        goal.isArchived = true
        context.insert(goal)
        let repository = SwiftDataSavingsRepository(modelContext: context, calendar: calendar)

        try repository.setArchived(false, for: goal)
        try repository.processAutomaticBookings(for: goal, transactions: [])

        let dates = try context.fetch(FetchDescriptor<SavingsContribution>()).map(\.date)
        #expect(dates.allSatisfy { $0 >= today })
    }
}
