import Foundation
import Testing
@testable import ElyraBudget

/// Die Monate im Verlauf der Statistik und „Übrig geblieben“.
@MainActor
extension ElyraBudgetTests {
    private func day(_ month: Int, _ day: Int, year: Int = 2026) -> Date {
        Calendar.current.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    @Test func historyHasTheMonthsUpToTheChosenOne() {
        let rows = [
            Transaction(title: "Alt", amount: 999, date: day(9, 30, year: 2025)),
            Transaction(title: "Oktober", amount: 10, date: day(10, 1, year: 2025)),
            Transaction(title: "Gehalt", amount: 2_000, date: day(12, 1, year: 2025), type: .income),
            Transaction(title: "Januar", amount: 40, date: day(1, 31)),
            Transaction(title: "Danach", amount: 999, date: day(2, 1))
        ]
        let history = AnalyticsMonth.history(transactions: rows, endingAt: day(1, 15))

        #expect(history.map { Calendar.current.component(.month, from: $0.month) } == [10, 11, 12, 1])
        #expect(history.map(\.spent) == [10, 0, 0, 40])
        #expect(history.map(\.income) == [0, 0, 2_000, 0])
    }

    @Test func leftOverIsIncomeMinusSpending() {
        let summary = AnalyticsSummary(transactions: [
            Transaction(title: "Gehalt", amount: 100, type: .income),
            Transaction(title: "Einkauf", amount: 130)
        ])
        #expect(summary.leftOver == -30)
    }
}
