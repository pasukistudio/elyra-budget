import Foundation
import SwiftData

/// Looks at the local data before it is transferred: what there is, and what
/// would be lost or rejected. Reads only.
@MainActor
enum TransferCheck {
    struct Area: Equatable {
        var name: String
        var budgets = 0
        var transactions = 0
        var fixedCosts = 0
        var savingsGoals = 0
        var contributions = 0
        var transactionSum: Decimal = 0
        var contributionSum: Decimal = 0
    }

    struct Result: Equatable {
        var areas: [Area] = []
        /// Anything here means: do not transfer yet.
        var problems: [String] = []
    }

    static func run(_ context: ModelContext) throws -> Result {
        var result = Result()
        let groups = try context.fetch(FetchDescriptor<BudgetGroup>())
        let budgets = try context.fetch(FetchDescriptor<Budget>())
        let transactions = try context.fetch(FetchDescriptor<Transaction>())
        let fixedCosts = try context.fetch(FetchDescriptor<FixedCost>())
        let goals = try context.fetch(FetchDescriptor<SavingsGoal>())
        let contributions = try context.fetch(FetchDescriptor<SavingsContribution>())

        for group in groups.sorted(by: { $0.name < $1.name }) {
            var area = Area(name: group.name)
            area.budgets = group.budgets?.count ?? 0
            area.transactions = group.transactions?.count ?? 0
            area.fixedCosts = group.fixedCosts?.count ?? 0
            area.savingsGoals = group.savingsGoals?.count ?? 0
            let items = (group.savingsGoals ?? []).flatMap { $0.contributions ?? [] }
            area.contributions = items.count
            area.transactionSum = (group.transactions ?? []).reduce(0) { $0 + $1.amount }
            area.contributionSum = items.reduce(0) { $0 + $1.amount }
            result.areas.append(area)
        }

        func report(_ count: Int, _ text: (Int) -> String) {
            if count > 0 { result.problems.append(text(count)) }
        }
        report(budgets.filter { $0.group == nil }.count) { String(localized: "\($0) Budgets ohne Bereich") }
        report(transactions.filter { $0.group == nil }.count) { String(localized: "\($0) Buchungen ohne Bereich") }
        report(fixedCosts.filter { $0.group == nil }.count) { String(localized: "\($0) Fixkosten ohne Bereich") }
        report(goals.filter { $0.group == nil }.count) { String(localized: "\($0) Sparziele ohne Bereich") }
        report(contributions.filter { $0.goal?.group == nil }.count) { String(localized: "\($0) Sparbeiträge ohne Sparziel oder Bereich") }

        func duplicates(_ ids: [UUID]) -> Int { ids.count - Set(ids).count }
        report(
            duplicates(groups.map(\.id)) + duplicates(budgets.map(\.id))
                + duplicates(transactions.map(\.id)) + duplicates(fixedCosts.map(\.id))
                + duplicates(goals.map(\.id)) + duplicates(contributions.map(\.id))
        ) { String(localized: "\($0) doppelte IDs") }

        // The database keeps two decimal places.
        func tooPrecise(_ amount: Decimal) -> Bool {
            var value = amount
            var rounded = Decimal()
            NSDecimalRound(&rounded, &value, 2, .plain)
            return rounded != amount
        }
        report(
            transactions.filter { tooPrecise($0.amount) }.count
                + contributions.filter { tooPrecise($0.amount) }.count
        ) { String(localized: "\($0) Beträge mit mehr als zwei Nachkommastellen") }
        report(
            fixedCosts.filter { !(1...31).contains($0.dayOfMonth) }.count
                + goals.filter { !(1...31).contains($0.dayOfMonth) }.count
        ) { String(localized: "\($0) ungültige Tage im Monat") }
        report(
            fixedCosts.filter {
                RecurrenceFrequency(rawValue: $0.frequencyRawValue) == nil
                    || RecurrenceSchedule(rawValue: $0.scheduleRawValue) == nil
            }.count + goals.filter {
                RecurrenceFrequency(rawValue: $0.frequencyRawValue) == nil
                    || RecurrenceSchedule(rawValue: $0.scheduleRawValue) == nil
            }.count
        ) { String(localized: "\($0) unbekannte Wiederholungen") }
        return result
    }
}
