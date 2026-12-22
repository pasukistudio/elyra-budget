import Foundation
import SwiftData

/// Automatische Buchungen nachholen, wie iOS beim Start.
@MainActor
enum MacMaintenance {
    static func processAutomaticBookings(_ context: ModelContext) {
        do {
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
            AppLogger.persistence.error("Automatische Buchungen fehlgeschlagen: \(error)")
        }
    }
}
