import Foundation
import Testing
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    private func isolatedDefaults() -> UserDefaults {
        let name = "elyra.tests.notifications.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private func day(_ offset: Int, from start: Date) -> Date {
        Calendar.current.date(byAdding: .day, value: offset, to: start) ?? start
    }

    @Test func reminderCapacityKeepsTheSoonestOfBothKinds() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let fixed = (0..<10).map { day($0 * 2, from: start) }       // days 0, 2, 4 ...
        let savings = (0..<10).map { day($0 * 2 + 1, from: start) } // days 1, 3, 5 ...

        let split = NotificationPlanning.allocate(fixedCosts: fixed, savings: savings, capacity: 7)
        #expect(split.fixedCosts == 4 && split.savings == 3)
        #expect(split.fixedCosts + split.savings == 7)

        // One kind alone may use everything.
        let alone = NotificationPlanning.allocate(fixedCosts: fixed, savings: [], capacity: 6)
        #expect(alone.fixedCosts == 6 && alone.savings == 0)

        // Fewer reminders than room: all of them.
        let few = NotificationPlanning.allocate(fixedCosts: Array(fixed.prefix(2)), savings: [savings[0]], capacity: 56)
        #expect(few.fixedCosts == 2 && few.savings == 1)

        let none = NotificationPlanning.allocate(fixedCosts: fixed, savings: savings, capacity: 0)
        #expect(none.fixedCosts == 0 && none.savings == 0)
    }

    @Test func systemLimitLeavesRoomForTheOtherNotifications() {
        #expect(NotificationPlanning.reminderCapacity + NotificationPlanning.reservedSlots == 64)
        #expect(NotificationPlanning.reminderCapacity > 0)
    }

    @Test func aBudgetWarningComesOncePerThresholdAndMonth() {
        let defaults = isolatedDefaults()
        let calendar = Calendar.current
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let group = BudgetGroup(name: "Haushalt")
        let budget = Budget(name: "Essen", limit: 100, group: group)
        let spending = Transaction(title: "Einkauf", amount: 80, type: .expense, budget: budget, group: group)
        spending.date = now

        func due(_ moment: Date) -> [BudgetWarning] {
            NotificationPlanning.dueBudgetWarnings(
                budgets: [budget], transactions: [spending],
                defaultThresholds: (70, 100), now: moment, calendar: calendar, defaults: defaults
            )
        }

        let first = due(now)
        #expect(first.map(\.threshold) == [group.greenBudgetThreshold])
        for warning in first { defaults.set(true, forKey: warning.key) }

        // The next days of the same month say nothing more.
        #expect(due(day(1, from: now)).isEmpty)
        #expect(due(now).isEmpty)

        // A higher threshold is a new warning.
        spending.amount = 120
        let more = due(now)
        #expect(more.map(\.threshold) == [group.orangeBudgetThreshold])
    }

    @Test func aThresholdIsReachedExactlyWithoutRoundingErrors() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        // 57 of 100 as a fraction in floating point is 56.99999999999999.
        for threshold in [29, 57, 58, 113] {
            let budget = Budget(name: "Essen", limit: 100)
            let spending = Transaction(
                title: "Einkauf", amount: Decimal(threshold), type: .expense, budget: budget
            )
            spending.date = now
            let due = NotificationPlanning.dueBudgetWarnings(
                budgets: [budget], transactions: [spending],
                defaultThresholds: (threshold, 1000), now: now, calendar: Calendar.current,
                defaults: isolatedDefaults()
            )
            #expect(due.map(\.threshold) == [threshold])
        }
    }

    @Test func aWarningSentInTheNextMonthIsNew() {
        let defaults = isolatedDefaults()
        let calendar = Calendar.current
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let nextMonth = calendar.date(byAdding: .month, value: 1, to: now) ?? now
        let budget = Budget(name: "Essen", limit: 100)
        let first = NotificationPlanning.budgetWarningKey(budget: budget.id, threshold: 70, now: now, calendar: calendar)
        let later = NotificationPlanning.budgetWarningKey(budget: budget.id, threshold: 70, now: nextMonth, calendar: calendar)
        let sameMonth = NotificationPlanning.budgetWarningKey(
            budget: budget.id, threshold: 70, now: day(1, from: now), calendar: calendar
        )
        #expect(first != later)
        if calendar.isDate(day(1, from: now), equalTo: now, toGranularity: .month) {
            #expect(first == sameMonth)
        }
    }

    @Test func aWarningAlreadySentUnderTheOldDailyKeyIsNotRepeated() {
        let defaults = isolatedDefaults()
        let calendar = Calendar.current
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let group = BudgetGroup(name: "Haushalt")
        let budget = Budget(name: "Essen", limit: 100, group: group)
        let spending = Transaction(title: "Einkauf", amount: 80, type: .expense, budget: budget, group: group)
        spending.date = now

        let parts = calendar.dateComponents([.year, .month, .day], from: now)
        defaults.set(
            true,
            forKey: "elyraBudget.notification.budget.Essen.\(parts.year!)-\(parts.month!)-\(parts.day!).\(group.greenBudgetThreshold)"
        )
        let due = NotificationPlanning.dueBudgetWarnings(
            budgets: [budget], transactions: [spending],
            defaultThresholds: (70, 100), now: now, calendar: calendar, defaults: defaults
        )
        #expect(due.isEmpty)
    }

    @Test func archivedOrUnlimitedBudgetsGiveNoWarning() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let archived = Budget(name: "Alt", limit: 10)
        archived.isArchived = true
        let unlimited = Budget(name: "Frei", limit: 0)
        let spending = [
            Transaction(title: "A", amount: 50, type: .expense, budget: archived),
            Transaction(title: "B", amount: 50, type: .expense, budget: unlimited)
        ]
        spending.forEach { $0.date = now }
        let due = NotificationPlanning.dueBudgetWarnings(
            budgets: [archived, unlimited], transactions: spending,
            defaultThresholds: (70, 100), now: now, calendar: .current, defaults: isolatedDefaults()
        )
        #expect(due.isEmpty)
    }

    @Test func amountsInNotificationTextsUseTheCurrencyFormat() {
        let german = Locale(identifier: "de_DE")
        let euro = NotificationPlanning.formatted(Decimal(string: "1234.5")!, currencyCode: "EUR", locale: german)
        #expect(euro.contains("1.234,50") && euro.contains("€"))
        let dollar = NotificationPlanning.formatted(12, currencyCode: "USD", locale: german)
        #expect(dollar.contains("12,00") && dollar.contains("$"))
        #expect(NotificationPlanning.bookingCount(1) == "1 Buchung")
        #expect(NotificationPlanning.bookingCount(3) == "3 Buchungen")
    }
}
