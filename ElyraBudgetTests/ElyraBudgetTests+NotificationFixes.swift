import Foundation
import Testing
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    private var gmt: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private func at(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0) -> Date {
        gmt.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    // MARK: - #492 midnight of the 1st

    @Test func midnightOfTheFirstBelongsToTheNewMonthOnly() {
        let november = gmt.dateInterval(of: .month, for: at(2026, 11, 15))!
        let first = Transaction(title: "A", amount: 1, date: at(2026, 11, 1), type: .expense)
        let next = Transaction(title: "B", amount: 2, date: at(2026, 12, 1), type: .expense)
        let found = NotificationPlanning.transactions([first, next], in: november)
        #expect(found.map(\.title) == ["A"])
    }

    /// Booked in Berlin at midnight of the 1st, read on a device in London:
    /// the monthly summary counts it where the overview does.
    @Test func monthlySummaryCountsAnAutomaticBookingOnItsOccurrenceDay() {
        var london = Calendar(identifier: .gregorian)
        london.timeZone = TimeZone(identifier: "Europe/London")!
        var berlin = london
        berlin.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let midnight = berlin.date(from: DateComponents(year: 2026, month: 11, day: 1))!
        let rent = Transaction(title: "Miete", amount: 800, date: midnight, type: .expense)
        rent.fixedCostOccurrenceDate = midnight
        let november = london.dateInterval(of: .month, for: at(2026, 11, 15, 12))!
        #expect(NotificationPlanning.transactions([rent], in: november, calendar: london).count == 1)
    }

    @Test func anExpenseAtMidnightOfNextMonthIsNotUnusualThisMonth() {
        let history = (1...12).map {
            Transaction(title: "Alt", amount: 20, date: at(2026, 10, $0), type: .expense)
        }
        let next = Transaction(title: "Neu", amount: 150, date: at(2027, 1, 1), type: .expense)
        next.createdAt = at(2026, 12, 30)
        #expect(NotificationPlanning.unusualExpenses(
            transactions: history + [next], now: at(2026, 12, 31), calendar: gmt
        ).isEmpty)
    }

    // MARK: - #510 quiet hours around nine

    @Test func aReminderWaitingForTheEndOfTheQuietHoursStaysPlanned() {
        let quiet = QuietHours(isEnabled: true, start: 22, end: 12)
        let due = at(2026, 12, 10)
        #expect(FixedCostNotificationScheduler.reminderDate(
            for: due, now: at(2026, 12, 10, 10), calendar: gmt, quietHours: quiet
        ) == at(2026, 12, 10, 12))
        // After the quiet hours it has been shown.
        #expect(FixedCostNotificationScheduler.reminderDate(
            for: due, now: at(2026, 12, 10, 13), calendar: gmt, quietHours: quiet
        ) == nil)
    }

    @Test func aFixedCostDueTodayKeepsItsReminderDuringTheQuietHours() {
        let cost = FixedCost(
            title: "Miete", amount: 30, frequency: .monthly,
            anchorDate: at(2026, 12, 10), dayOfMonth: 10,
            automaticBooking: false, reminderEnabled: true
        )
        let dates = FixedCostNotificationScheduler.plannedRequests(
            fixedCosts: [cost], transactions: [], now: at(2026, 12, 10, 10), calendar: gmt,
            quietHours: QuietHours(isEnabled: true, start: 22, end: 12)
        ).map(\.date)
        #expect(dates.first == at(2026, 12, 10, 12))
    }

    @Test func aSavingsReminderWaitingForTheEndOfTheQuietHoursStaysPlanned() {
        let goal = SavingsGoal(
            name: "Urlaub", targetAmount: nil, contributionAmount: 100,
            frequency: .monthly, anchorDate: at(2026, 12, 10),
            automaticBooking: true
        )
        let reminders = NotificationPlanning.savingsReminders(
            goals: [goal], transactions: [], now: at(2026, 12, 10, 10), calendar: gmt,
            quietHours: QuietHours(isEnabled: true, start: 22, end: 12)
        )
        #expect(reminders.first?.reminder == at(2026, 12, 10, 12))
    }

    // MARK: - #511 currencies

    @Test func unusualExpensesCompareWithinOneCurrency() {
        let euro = BudgetGroup(name: "Privat")
        euro.currencyRawValue = "EUR"
        let yen = BudgetGroup(name: "Japan")
        yen.currencyRawValue = "JPY"
        func expense(_ amount: Decimal, _ group: BudgetGroup, _ date: Date) -> Transaction {
            let transaction = Transaction(
                title: "Ausgabe", amount: amount, date: date, type: .expense, group: group
            )
            transaction.createdAt = date
            return transaction
        }
        let history = (1...12).map { expense(20, euro, at(2026, 10, $0)) }
        let now = at(2026, 12, 4, 12)

        // 3000 yen is no more than the 20 euros of before.
        #expect(NotificationPlanning.unusualExpenses(
            transactions: history + [expense(3_000, yen, now)], now: now, calendar: gmt
        ).isEmpty)

        // With its own history the other currency warns as usual.
        let yenHistory = (1...12).map { expense(2_000, yen, at(2026, 9, $0)) }
        let high = expense(9_000, yen, now)
        let found = NotificationPlanning.unusualExpenses(
            transactions: history + yenHistory + [high, expense(30, euro, now)],
            now: now, calendar: gmt
        )
        #expect(found.count == 1 && found.first === high)
    }
}
