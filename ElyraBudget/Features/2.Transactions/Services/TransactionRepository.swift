import Foundation
import SwiftData

/// The values a user can edit on a transaction. Title, note and amount are
/// expected to be cleaned already.
struct TransactionDraft {
    var title: String
    var amount: Decimal
    var date: Date
    var note: String
    var type: TransactionType
    var budget: Budget?
    var group: BudgetGroup?
    var receiptFilename: String?
    var receiptData: Data?
}

/// Savings data the round-up of a transaction depends on.
struct RoundUpContext {
    var savingsGoals: [SavingsGoal]
    var contributions: [SavingsContribution]
}

enum TransactionRepositoryError: Error {
    case roundUpFailed(Error)
    case linkedContributionsUnavailable(Error)
}

/// All writes to transactions. Views depend on this instead of
/// `ModelContext` so the storage behind it can be replaced later.
@MainActor
protocol TransactionRepository {
    func create(_ draft: TransactionDraft, roundUp: RoundUpContext) throws
    /// Updates the transaction and keeps a linked savings contribution in step.
    func update(_ transaction: Transaction, with draft: TransactionDraft, roundUp: RoundUpContext) throws
    /// Deletes the transaction together with its savings contributions.
    func delete(_ transaction: Transaction) throws
    /// Creates all transactions, or none of them.
    func importTransactions(_ drafts: [TransactionDraft], roundUp: RoundUpContext) throws
}

@MainActor
struct SwiftDataTransactionRepository: TransactionRepository {
    let modelContext: ModelContext

    func create(_ draft: TransactionDraft, roundUp: RoundUpContext) throws {
        // Insert before applying the round-up so the transaction and its
        // automatic savings contribution are committed together.
        try insert(draft, roundUp: roundUp)
        try saveOrRollback()
    }

    func importTransactions(_ drafts: [TransactionDraft], roundUp: RoundUpContext) throws {
        for draft in drafts {
            try insert(draft, roundUp: roundUp)
        }
        try saveOrRollback()
    }

    func update(_ transaction: Transaction, with draft: TransactionDraft, roundUp: RoundUpContext) throws {
        let receiptChanged = transaction.receiptFilename != draft.receiptFilename
            || transaction.receiptData != draft.receiptData
        let amountChanged = transaction.amount != draft.amount
        let dateChanged = transaction.date != draft.date
        var deletedContributionID: UUID?

        transaction.title = draft.title
        transaction.amount = draft.amount
        transaction.date = draft.date
        transaction.note = draft.note
        transaction.receiptFilename = draft.receiptFilename
        transaction.receiptData = draft.receiptData
        if receiptChanged {
            transaction.receiptRecordName = receiptRecordName(for: transaction.id, draft: draft)
        }
        transaction.type = draft.type
        transaction.budget = draft.budget
        transaction.group = draft.group

        // A savings contribution is represented by a linked expense.
        // If that expense is converted to another transaction type, the
        // contribution must not remain in the savings goal unnoticed.
        if draft.type != .expense,
           let contributionID = transaction.savingsContributionID {
            if let contribution = roundUp.contributions.first(where: { $0.id == contributionID }) {
                modelContext.delete(contribution)
                deletedContributionID = contributionID
            }
            transaction.savingsContributionID = nil
            transaction.savingsGoalID = nil
            transaction.savingsGoalOccurrenceDate = nil
        } else if amountChanged || dateChanged,
                  let contributionID = transaction.savingsContributionID,
                  let contribution = roundUp.contributions.first(where: { $0.id == contributionID }) {
            let sign: Decimal = contribution.amount < 0 ? -1 : 1
            let linkedAmount = transaction.fixedCostID == nil
                ? draft.amount
                : min(abs(contribution.amount), draft.amount)
            contribution.amount = linkedAmount * sign
            contribution.date = draft.date
            contribution.updatedAt = .now
            if contribution.occurrenceDate != nil {
                contribution.occurrenceDate = draft.date
            }
            if transaction.fixedCostID != nil {
                transaction.savingsGoalCoveredAmount = linkedAmount > 0 ? linkedAmount : nil
                transaction.fixedCostOccurrenceDate = draft.date
            } else if transaction.savingsGoalOccurrenceDate != nil {
                transaction.savingsGoalOccurrenceDate = draft.date
            }
        }

        // A fixed-cost booking is always an expense. Do not leave its
        // scheduler metadata attached after changing its type.
        if draft.type != .expense {
            transaction.fixedCostID = nil
            transaction.fixedCostOccurrenceDate = nil
            transaction.fixedCostBookingAutomatic = nil
            transaction.savingsGoalCoveredAmount = nil
        }

        // Only reset the base amount when the user actually changed the amount.
        // Editing the title or note must preserve an existing round-up.
        if amountChanged {
            transaction.roundUpOriginalAmount = nil
        }

        transaction.updatedAt = .now
        try applyRoundUp(to: transaction, group: draft.group, roundUp: roundUp, persistImmediately: true)

        let groupID = draft.group?.id
        if let deletedContributionID, let groupID {
            CloudKitSharedAreaService.prepareDeletion(
                key: deletedContributionID.uuidString,
                kind: .contribution,
                groupID: groupID,
                modelContext: modelContext
            )
        }
        try saveOrRollback()
        if let deletedContributionID, let groupID {
            CloudKitSharedAreaService.finalizeDeletion(
                key: deletedContributionID.uuidString,
                kind: .contribution,
                groupID: groupID
            )
        }
    }

    func delete(_ transaction: Transaction) throws {
        let groupID = transaction.effectiveGroup?.id
        let transactionKey = transaction.id.uuidString
        var contributionKeys: [String] = []
        let linkedContributionIDs = [
            transaction.savingsContributionID,
            transaction.roundUpSavingsContributionID
        ].compactMap { $0 }
        if !linkedContributionIDs.isEmpty {
            do {
                let contributions = try modelContext.fetch(
                    FetchDescriptor<SavingsContribution>(
                        predicate: #Predicate { linkedContributionIDs.contains($0.id) }
                    )
                )
                for contribution in contributions {
                    contributionKeys.append(contribution.id.uuidString)
                    modelContext.delete(contribution)
                }
            } catch {
                modelContext.rollback()
                throw TransactionRepositoryError.linkedContributionsUnavailable(error)
            }
        }
        modelContext.delete(transaction)

        if let groupID {
            for key in contributionKeys {
                CloudKitSharedAreaService.prepareDeletion(
                    key: key, kind: .contribution, groupID: groupID, modelContext: modelContext
                )
            }
            CloudKitSharedAreaService.prepareDeletion(
                key: transactionKey, kind: .transaction, groupID: groupID, modelContext: modelContext
            )
        }
        try saveOrRollback()
        if let groupID {
            for key in contributionKeys {
                CloudKitSharedAreaService.finalizeDeletion(key: key, kind: .contribution, groupID: groupID)
            }
            CloudKitSharedAreaService.finalizeDeletion(key: transactionKey, kind: .transaction, groupID: groupID)
        }
    }

    private func insert(_ draft: TransactionDraft, roundUp: RoundUpContext) throws {
        let transaction = Transaction(
            title: draft.title,
            amount: draft.amount,
            date: draft.date,
            note: draft.note,
            type: draft.type,
            budget: draft.budget,
            group: draft.group
        )
        transaction.receiptFilename = draft.receiptFilename
        transaction.receiptData = draft.receiptData
        transaction.receiptRecordName = receiptRecordName(for: transaction.id, draft: draft)
        modelContext.insert(transaction)
        try applyRoundUp(to: transaction, group: draft.group, roundUp: roundUp, persistImmediately: false)
    }

    private func applyRoundUp(
        to transaction: Transaction,
        group: BudgetGroup?,
        roundUp: RoundUpContext,
        persistImmediately: Bool
    ) throws {
        do {
            try TransactionRoundUpService.applyIfNeeded(
                to: transaction,
                group: group,
                savingsGoals: roundUp.savingsGoals,
                contributions: roundUp.contributions,
                modelContext: modelContext,
                persistImmediately: persistImmediately
            )
        } catch {
            // Do not leave half-applied changes behind for a later autosave.
            modelContext.rollback()
            throw TransactionRepositoryError.roundUpFailed(error)
        }
    }

    private func receiptRecordName(for id: UUID, draft: TransactionDraft) -> String? {
        draft.receiptData != nil || draft.receiptFilename != nil
            ? "receipt-\(id.uuidString)"
            : nil
    }

    private func saveOrRollback() throws {
        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            throw error
        }
    }
}
