import Foundation
import SwiftData

/// Was iOS beim Start tut: der persönliche Bereich und fällige Buchungen.
@MainActor
enum MacMaintenance {
    static func run(_ context: ModelContext) {
        do {
            // Ein neuer Stand braucht einen Bereich und Einstellungen.
            if try context.fetchCount(FetchDescriptor<BudgetGroup>()) == 0 {
                context.insert(BudgetGroup.personal())
            }
            if try context.fetchCount(FetchDescriptor<UserSettings>()) == 0 {
                context.insert(UserSettings())
            }
            try context.save()
            try FixedCostScheduler.processAutomaticBookings(
                fixedCosts: context.fetch(FetchDescriptor<FixedCost>()),
                savingsGoals: context.fetch(FetchDescriptor<SavingsGoal>()),
                transactions: context.fetch(FetchDescriptor<Transaction>()),
                modelContext: context
            )
            try SavingsGoalScheduler.processAutomaticBookings(
                goals: context.fetch(FetchDescriptor<SavingsGoal>()),
                transactions: context.fetch(FetchDescriptor<Transaction>()),
                modelContext: context
            )
        } catch {
            context.rollback()
            AppLogger.persistence.error("Start-Aufgaben fehlgeschlagen: \(error)")
        }
    }
}
