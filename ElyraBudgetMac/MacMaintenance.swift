import Foundation
import SwiftData

/// Was iOS beim Start tut, in derselben Reihenfolge. Jeder Schritt für sich,
/// damit ein Fehler die anderen nicht aufhält.
@MainActor
enum MacMaintenance {
    static func run(_ context: ModelContext) {
        step(context, "Bereiche") {
            _ = try BudgetGroupMigration.ensureDefaultGroupAndMigrate(in: context)
            try BudgetGroupMigration.ensureAtLeastOneActiveGroup(in: context)
            if try context.fetchCount(FetchDescriptor<UserSettings>()) == 0 {
                context.insert(UserSettings())
                try context.save()
            }
        }
        step(context, "Dubletten") { try DuplicateRecordCleaner.run(in: context) }
        step(context, "Währungen") { try BudgetGroupMigration.assignOwnCurrencyToAreas(in: context) }
        step(context, "Aufräumen") {
            try SwiftDataBudgetRepository(modelContext: context).purgeHidden()
            try SwiftDataSavingsRepository(modelContext: context)
                .migrateLegacyGoals(context.fetch(FetchDescriptor<SavingsGoal>()))
        }
        step(context, "Sparbuchungen") {
            try SavingsGoalScheduler.processAutomaticBookings(
                goals: context.fetch(FetchDescriptor<SavingsGoal>()),
                transactions: context.fetch(FetchDescriptor<Transaction>()),
                modelContext: context
            )
        }
        step(context, "Fixkosten") {
            try FixedCostScheduler.processAutomaticBookings(
                fixedCosts: context.fetch(FetchDescriptor<FixedCost>()),
                savingsGoals: context.fetch(FetchDescriptor<SavingsGoal>()),
                transactions: context.fetch(FetchDescriptor<Transaction>()),
                modelContext: context
            )
        }
        step(context, "Aufrunden") {
            try TransactionRoundUpService.applyAllIfNeeded(
                transactions: context.fetch(FetchDescriptor<Transaction>()),
                groups: context.fetch(FetchDescriptor<BudgetGroup>()),
                savingsGoals: context.fetch(FetchDescriptor<SavingsGoal>()),
                contributions: context.fetch(FetchDescriptor<SavingsContribution>()),
                modelContext: context
            )
        }
    }

    private static func step(_ context: ModelContext, _ name: String, _ action: () throws -> Void) {
        do {
            try action()
        } catch {
            context.rollback()
            AppLogger.persistence.error("Start-Aufgabe \(name) fehlgeschlagen: \(error)")
        }
    }
}
