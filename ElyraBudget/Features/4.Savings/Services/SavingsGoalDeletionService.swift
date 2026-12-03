import Foundation
import SwiftData

/// Keeps historical transactions intact when their savings goal is deleted.
/// Savings contributions are owned by the goal and therefore removed, but the
/// corresponding cash movements remain in the transaction history.
enum SavingsGoalDeletionService {
    static func detachTransactions(
        for goal: SavingsGoal,
        modelContext: ModelContext
    ) throws {
        let contributionIDs = Set((goal.contributions ?? []).map(\.id))
        let goalID = goal.id
        let transactions = try modelContext.fetch(
            FetchDescriptor<Transaction>(
                predicate: #Predicate {
                    $0.savingsGoalID == goalID
                        || $0.savingsContributionID != nil
                        || $0.roundUpSavingsContributionID != nil
                }
            )
        )

        for transaction in transactions {
            let isGoalTransaction = transaction.savingsGoalID == goal.id
            let isLinkedContribution = transaction.savingsContributionID
                .map(contributionIDs.contains) ?? false
            let isRoundUpContribution = transaction.roundUpSavingsContributionID
                .map(contributionIDs.contains) ?? false

            guard isGoalTransaction || isLinkedContribution || isRoundUpContribution else {
                continue
            }

            if isGoalTransaction {
                transaction.savingsGoalID = nil
                transaction.savingsGoalOccurrenceDate = nil
            }
            if isLinkedContribution {
                transaction.savingsContributionID = nil
            }
            if isRoundUpContribution {
                // Removing the reserve also removes its extra contribution.
                // Restore the original purchase amount so history and budget
                // totals no longer include a round-up without a reserve.
                if let originalAmount = transaction.roundUpOriginalAmount {
                    transaction.amount = originalAmount
                }
                transaction.roundUpOriginalAmount = nil
                transaction.roundUpSavingsContributionID = nil
            }
            transaction.updatedAt = .now
        }
    }
}
