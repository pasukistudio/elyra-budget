#if ACCOUNT
import Foundation
import SwiftData
import os

/// Repairs what `TransferCheck` would reject, so the switch can go on: the
/// same ID twice, entries without an area and amounts with more than two
/// decimal places. Runs after the backup has been written.
@MainActor
enum TransferRepair {
    struct Report: Equatable {
        /// Entries without an area that were assigned to one.
        var assigned = 0
        /// Entries that belonged to nothing and were removed.
        var removed = 0
        /// Copies with the same ID that were merged into one.
        var merged = 0
        /// Amounts rounded to two decimal places.
        var rounded = 0

        var isEmpty: Bool { assigned + removed + merged + rounded == 0 }

        /// In words for the person, nil if nothing was repaired.
        var summary: String? {
            guard !isEmpty else { return nil }
            var parts: [String] = []
            if merged > 0 { parts.append("\(merged) doppelte Einträge zusammengeführt") }
            if assigned > 0 { parts.append("\(assigned) Einträge ohne Bereich einem Bereich zugeordnet") }
            if removed > 0 { parts.append("\(removed) verwaiste Einträge entfernt") }
            if rounded > 0 { parts.append("\(rounded) Beträge auf zwei Nachkommastellen gerundet") }
            return "Vor der Übertragung automatisch repariert: " + parts.joined(separator: ", ")
                + ". Die Sicherung enthält den Stand davor."
        }
    }

    @discardableResult
    static func run(_ context: ModelContext) throws -> Report {
        var report = Report()
        do {
            report.merged = try DuplicateRecordCleaner.run(in: context)

            // Savings payments without a goal belong to nothing.
            for contribution in try context.fetch(FetchDescriptor<SavingsContribution>()) where contribution.goal == nil {
                context.delete(contribution)
                report.removed += 1
            }

            // The rest goes to the personal area, or to the first one.
            let budgets = try context.fetch(FetchDescriptor<Budget>()).filter { $0.group == nil }.count
            let transactions = try context.fetch(FetchDescriptor<Transaction>()).filter { $0.group == nil }.count
            let fixedCosts = try context.fetch(FetchDescriptor<FixedCost>()).filter { $0.group == nil }.count
            let goals = try context.fetch(FetchDescriptor<SavingsGoal>()).filter { $0.group == nil }.count
            let orphans = budgets + transactions + fixedCosts + goals
            if orphans > 0 {
                _ = try BudgetGroupMigration.ensureDefaultGroupAndMigrate(in: context)
                report.assigned = orphans
            }

            for transaction in try context.fetch(FetchDescriptor<Transaction>()) {
                if let value = roundedIfNeeded(transaction.amount) {
                    transaction.amount = value
                    report.rounded += 1
                }
            }
            for contribution in try context.fetch(FetchDescriptor<SavingsContribution>()) {
                if let value = roundedIfNeeded(contribution.amount) {
                    contribution.amount = value
                    report.rounded += 1
                }
            }
            if !report.isEmpty { try context.save() }
        } catch {
            context.rollback()
            throw error
        }
        if let summary = report.summary {
            AppLogger.persistence.info("Vor der Umstellung repariert: \(summary)")
        }
        return report
    }

    /// The rounded amount, or nil if it already has at most two decimal places.
    static func roundedIfNeeded(_ amount: Decimal) -> Decimal? {
        var value = amount
        var rounded = Decimal()
        NSDecimalRound(&rounded, &value, 2, .plain)
        return rounded == amount ? nil : rounded
    }
}
#endif
