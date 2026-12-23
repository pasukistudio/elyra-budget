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
    /// Fixed ID for a new booking (a booking from the watch keeps the ID it
    /// was entered with, so a repeated delivery is recognised).
    var id: UUID?
}

/// Savings data the round-up of a transaction depends on.
struct RoundUpContext {
    var savingsGoals: [SavingsGoal]
    var contributions: [SavingsContribution]
}

enum TransactionRepositoryError: Error {
    /// The booking belongs to a fixed cost or savings goal of its area.
    case cannotChangeArea
    /// A higher withdrawal would leave the savings goal below zero.
    case withdrawalExceedsSavings
    case roundUpFailed(Error)
    case linkedContributionsUnavailable(Error)
}

/// All writes to transactions. Views depend on this instead of
/// `ModelContext` so the storage behind it can be replaced later.
@MainActor
protocol TransactionRepository {
    func create(_ draft: TransactionDraft, roundUp: RoundUpContext) throws
    /// Updates the transaction and keeps a linked savings contribution in step.
    /// A draft for another area moves it there under a new ID.
    func update(_ transaction: Transaction, with draft: TransactionDraft, roundUp: RoundUpContext) throws
    /// Deletes the transaction together with its savings contributions.
    /// Returns what `restore` needs to undo it.
    @discardableResult
    func delete(_ transaction: Transaction) throws -> DeletedTransaction
    func restore(_ deleted: DeletedTransaction) throws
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
        try modelContext.saveOrRollback()
    }

    func importTransactions(_ drafts: [TransactionDraft], roundUp: RoundUpContext) throws {
        for draft in drafts {
            // Imported bookings are not rounded up.
            try insert(draft, roundUp: roundUp, roundsUp: false)
        }
        try modelContext.saveOrRollback()
    }

    /// Fixed costs and savings goals stay in their area, so their bookings do.
    static func canChangeArea(_ transaction: Transaction) -> Bool {
        transaction.fixedCostID == nil
            && transaction.savingsGoalID == nil
            && transaction.savingsContributionID == nil
    }

    func update(_ transaction: Transaction, with draft: TransactionDraft, roundUp: RoundUpContext) throws {
        let previousReceipt = transaction.receiptFilename
        if let old = transaction.effectiveGroup, let new = draft.group, old !== new {
            try BudgetGroup.requireSameCurrency(from: old, to: new)
            try move(transaction, with: draft, roundUp: roundUp)
            removeReceiptFileIfUnused(previousReceipt, keeping: draft.receiptFilename)
            return
        }
        var draft = draft
        draft.date = OccurrenceDay.storedDate(
            choosing: draft.date,
            insteadOf: transaction.date,
            occurrence: transaction.fixedCostOccurrenceDate ?? transaction.savingsGoalOccurrenceDate,
            calendar: .autoupdatingCurrent
        )
        let receiptChanged = transaction.receiptFilename != draft.receiptFilename
            || transaction.receiptData != draft.receiptData
        let amountChanged = transaction.amount != draft.amount
        // A withdrawal from a goal is booked as a refund: only a change of the
        // type counts as converting it, not the type itself.
        let typeChanged = transaction.type != draft.type
        let dateChanged = transaction.date != draft.date
        // Before anything changes: raising a withdrawal takes more out of its goal.
        if !typeChanged, draft.type == .refund, draft.amount > transaction.amount,
           let contribution = roundUp.contributions.first(where: { $0.id == transaction.savingsContributionID }),
           contribution.amount < 0,
           let goal = contribution.goal,
           goal.savedAmount - contribution.amount < draft.amount {
            throw TransactionRepositoryError.withdrawalExceedsSavings
        }
        let previousOccurrences = Occurrences(transaction)
        let settled = try settledPlan(of: transaction)
        if amountChanged || dateChanged || draft.type != .expense,
           let contributionID = transaction.savingsContributionID {
            roundUp.contributions.first { $0.id == contributionID }?.goal?.skipPassedOccurrences()
        }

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

        // A savings contribution is represented by a linked booking (an
        // expense, or a refund for a withdrawal). If it is converted to another
        // type, the contribution must not remain in the goal unnoticed.
        if typeChanged,
           let contributionID = transaction.savingsContributionID {
            if let contribution = roundUp.contributions.first(where: { $0.id == contributionID }) {
                modelContext.delete(contribution)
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
            // A fixed cost paid from the goal stays the booking of its due
            // date, whatever day it is moved to. Otherwise that date would be
            // due again and could be paid from the goal a second time.
            if transaction.fixedCostID == nil, contribution.occurrenceDate != nil {
                contribution.occurrenceDate = draft.date
            }
            if transaction.fixedCostID != nil {
                transaction.savingsGoalCoveredAmount = linkedAmount > 0 ? linkedAmount : nil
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

        // Round-up was switched off since. A new amount or type no longer
        // fits the old difference, so its saving leaves the reserve. With
        // round-up on, applying it below takes care of this instead.
        if amountChanged || draft.type != .expense,
           draft.group?.roundUpTransactionsEnabled != true || TransactionRoundUpService.isExcluded(transaction),
           let contributionID = transaction.roundUpSavingsContributionID {
            if let contribution = roundUp.contributions.first(where: { $0.id == contributionID }) {
                modelContext.delete(contribution)
            }
            transaction.roundUpSavingsContributionID = nil
            transaction.roundUpOriginalAmount = nil
        }

        // An edit can detach the booking from its occurrence (other type or
        // date). Without a note the scheduler would book that day again.
        try skip(previousOccurrences, unlessStillCoveredBy: transaction)
        try keepPastClosed(settled, after: previousOccurrences, remaining: transaction)

        transaction.updatedAt = .now
        try applyRoundUp(to: transaction, group: draft.group, roundUp: roundUp, persistImmediately: true)

        try modelContext.saveOrRollback()
        removeReceiptFileIfUnused(previousReceipt, keeping: draft.receiptFilename)
    }

    /// Adds a receipt and nothing else: an edit would round the amount up.
    func attachReceipt(_ filename: String, data: Data?, to transaction: Transaction) throws {
        let previous = transaction.receiptFilename
        transaction.receiptFilename = filename
        transaction.receiptData = data
        transaction.receiptRecordName = "receipt-\(transaction.id.uuidString)"
        transaction.updatedAt = .now
        try modelContext.saveOrRollback()
        removeReceiptFileIfUnused(previous, keeping: filename)
    }

    /// Replaces the booking by a new one in the other area. With the old ID,
    /// the sync would take it for deleted in the old area, and others who
    /// share that area would never learn that it left.
    private func move(
        _ transaction: Transaction,
        with draft: TransactionDraft,
        roundUp: RoundUpContext
    ) throws {
        guard Self.canChangeArea(transaction) else {
            throw TransactionRepositoryError.cannotChangeArea
        }
        var draft = draft
        // Round up again by the rules of the new area, from the real amount.
        if draft.amount == transaction.amount, let original = transaction.roundUpOriginalAmount {
            draft.amount = original
        }
        let createdAt = transaction.createdAt
        if let contributionID = transaction.roundUpSavingsContributionID,
           let contribution = roundUp.contributions.first(where: { $0.id == contributionID }) {
            modelContext.delete(contribution)
        }
        modelContext.delete(transaction)

        try insert(draft, roundUp: roundUp, createdAt: createdAt)
        try modelContext.saveOrRollback()
    }

    @discardableResult
    func delete(_ transaction: Transaction) throws -> DeletedTransaction {
        // Reads fail too, after something is deleted already: nothing of that
        // may stay behind for a later save.
        do {
            return try deleteAndSave(transaction)
        } catch {
            modelContext.rollback()
            throw error
        }
    }

    private func deleteAndSave(_ transaction: Transaction) throws -> DeletedTransaction {
        var deleted = DeletedTransaction(transaction)
        let receipt = transaction.receiptFilename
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
                    deleted.contributions.append(.init(
                        id: contribution.id,
                        amount: contribution.amount,
                        date: contribution.date,
                        note: contribution.note,
                        automatic: contribution.automatic,
                        occurrenceDate: contribution.occurrenceDate,
                        goalID: contribution.goal?.id,
                        transactionID: contribution.transactionID
                    ))
                    contribution.goal?.skipPassedOccurrences()
                    modelContext.delete(contribution)
                }
            } catch {
                throw TransactionRepositoryError.linkedContributionsUnavailable(error)
            }
        }
        let occurrences = Occurrences(transaction)
        let settled = try settledPlan(of: transaction)
        let cost = try fixedCost(occurrences.fixedCostID)
        let skippedBefore = cost?.skippedOccurrences
        let effectiveBefore = settled?.configurationEffectiveDate
        try skip(occurrences, unlessStillCoveredBy: nil)
        if let cost, let day = occurrences.fixedCostDate, cost.skippedOccurrences != skippedBefore {
            deleted.skippedFixedCost = .init(ownerID: cost.id, day: day)
        }
        modelContext.delete(transaction)
        try keepPastClosed(settled, after: occurrences, remaining: nil)
        if let settled, settled.configurationEffectiveDate != effectiveBefore {
            deleted.reopenedPlan = .init(
                fixedCostID: settled.id,
                previous: effectiveBefore,
                current: settled.configurationEffectiveDate
            )
        }

        try modelContext.saveOrRollback()
        removeReceiptFileIfUnused(receipt, keeping: nil)
        return deleted
    }

    /// Removes the local copy of a receipt nobody refers to any more. The
    /// bytes travel in `receiptData`, so the file in the receipt folder is
    /// only a copy on this device; without this it would stay for good.
    /// Called after saving, so a failed save never loses a file.
    private func removeReceiptFileIfUnused(_ filename: String?, keeping kept: String?) {
        guard let filename, filename != kept else { return }
        TransactionReceiptService.removeFileIfUnused(named: filename, in: modelContext)
    }

    /// The installment plan this booking belongs to, if it is paid off.
    private func settledPlan(of transaction: Transaction) throws -> FixedCost? {
        guard let id = transaction.fixedCostID,
              let cost = try modelContext.fetch(
                  FetchDescriptor<FixedCost>(predicate: #Predicate { $0.id == id })
              ).first,
              InstallmentSchedule(cost, transactions: try bookings(of: id))?.isPaidOff == true
        else { return nil }
        return cost
    }

    /// A paid off plan that is open again goes on from today. Without this the
    /// months since the last rate would be booked at once.
    private func keepPastClosed(_ plan: FixedCost?, after old: Occurrences, remaining: Transaction?) throws {
        guard let plan else { return }
        // A manual rate that is gone stays due with its own date.
        let freedManualRate = !plan.automaticBooking && old.fixedCostDate != nil && remaining?.fixedCostID == nil
        guard !freedManualRate,
              InstallmentSchedule(plan, transactions: try bookings(of: plan.id))?.isPaidOff == false
        else { return }
        let today = Calendar.autoupdatingCurrent.startOfDay(for: .now)
        plan.configurationEffectiveDate = max(plan.configurationEffectiveDate ?? today, today)
        plan.updatedAt = .now
    }

    private func bookings(of fixedCostID: UUID) throws -> [Transaction] {
        let id: UUID? = fixedCostID
        return try modelContext.fetch(
            FetchDescriptor<Transaction>(predicate: #Predicate { $0.fixedCostID == id })
        ).filter { !$0.isDeleted }
    }

    /// The automatic occurrences a booking stands for.
    private struct Occurrences {
        var fixedCostID: UUID?
        var fixedCostDate: Date?
        var bookedAutomatically: Bool
        var savingsGoalID: UUID?
        var savingsGoalDate: Date?

        init(_ transaction: Transaction) {
            fixedCostID = transaction.fixedCostID
            fixedCostDate = transaction.fixedCostOccurrenceDate
            bookedAutomatically = transaction.fixedCostBookingAutomatic == true
            savingsGoalID = transaction.savingsGoalID
            savingsGoalDate = transaction.savingsGoalOccurrenceDate
        }
    }

    private func skip(_ old: Occurrences, unlessStillCoveredBy transaction: Transaction?) throws {
        let now = transaction.map(Occurrences.init)
        func sameDay(_ a: Date?, _ b: Date?) -> Bool {
            a.map { SkippedOccurrences.key(for: $0) } == b.map { SkippedOccurrences.key(for: $0) }
        }

        if let id = old.fixedCostID, let date = old.fixedCostDate,
           !(now?.fixedCostID == id && sameDay(now?.fixedCostDate, date)),
           let cost = try modelContext.fetch(
               FetchDescriptor<FixedCost>(predicate: #Predicate { $0.id == id })
           ).first,
           // A manually booked occurrence becomes due again; that is wanted.
           old.bookedAutomatically || cost.automaticBooking {
            cost.skippedOccurrences = SkippedOccurrences.adding(date, to: cost.skippedOccurrences)
            cost.updatedAt = .now
        }

        if let id = old.savingsGoalID, let date = old.savingsGoalDate,
           !(now?.savingsGoalID == id && sameDay(now?.savingsGoalDate, date)),
           let goal = try modelContext.fetch(
               FetchDescriptor<SavingsGoal>(predicate: #Predicate { $0.id == id })
           ).first {
            goal.skippedOccurrences = SkippedOccurrences.adding(date, to: goal.skippedOccurrences)
            goal.updatedAt = .now
        }
    }

    private func insert(
        _ draft: TransactionDraft,
        roundUp: RoundUpContext,
        createdAt: Date? = nil,
        roundsUp: Bool = true
    ) throws {
        let transaction = Transaction(
            title: draft.title,
            amount: draft.amount,
            date: draft.date,
            note: draft.note,
            type: draft.type,
            budget: draft.budget,
            group: draft.group
        )
        if let id = draft.id { transaction.id = id }
        transaction.receiptFilename = draft.receiptFilename
        transaction.receiptData = draft.receiptData
        transaction.receiptRecordName = receiptRecordName(for: transaction.id, draft: draft)
        if let createdAt { transaction.createdAt = createdAt }
        modelContext.insert(transaction)
        if roundsUp {
            try applyRoundUp(to: transaction, group: draft.group, roundUp: roundUp, persistImmediately: false)
        }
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

}
