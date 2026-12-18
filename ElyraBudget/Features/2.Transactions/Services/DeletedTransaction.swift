import Foundation
import OSLog
import SwiftData

/// Everything a deletion of a booking took away or changed, kept for a moment
/// to undo it.
struct DeletedTransaction: Equatable {
    struct Contribution: Equatable {
        var id: UUID
        var amount: Decimal
        var date: Date
        var note: String
        var automatic: Bool
        var occurrenceDate: Date?
        var goalID: UUID?
        var transactionID: UUID?
    }

    /// A day the deletion added to the skipped ones of a schedule.
    struct Skip: Equatable {
        var ownerID: UUID
        var day: Date
    }

    /// A paid off installment plan the deletion opened again.
    struct ReopenedPlan: Equatable {
        var fixedCostID: UUID
        var previous: Date?
        var current: Date?
    }

    var id: UUID
    var title: String
    var amount: Decimal
    var date: Date
    var note: String
    var typeRawValue: String
    var budgetID: UUID?
    var groupID: UUID?
    var receiptFilename: String?
    var receiptData: Data?
    /// The bytes of the local file, which the deletion removes.
    var receiptFile: Data?
    var fixedCostID: UUID?
    var fixedCostOccurrenceDate: Date?
    var fixedCostBookingAutomatic: Bool?
    var savingsGoalCoveredAmount: Decimal?
    var savingsGoalID: UUID?
    var savingsContributionID: UUID?
    var savingsGoalOccurrenceDate: Date?
    var roundUpOriginalAmount: Decimal?
    var roundUpSavingsContributionID: UUID?
    var createdAt: Date

    var contributions: [Contribution] = []
    var skippedFixedCost: Skip?
    var reopenedPlan: ReopenedPlan?

    /// Not for a booking the app made by itself. Its ID follows from its date:
    /// brought back under a new one, another device that booked the date again
    /// in between would keep both for good.
    var canBeUndone: Bool {
        savingsGoalOccurrenceDate == nil
            && (fixedCostOccurrenceDate == nil || fixedCostBookingAutomatic == false)
    }

    init(_ transaction: Transaction) {
        id = transaction.id
        title = transaction.title
        amount = transaction.amount
        date = transaction.date
        note = transaction.note
        typeRawValue = transaction.typeRawValue
        budgetID = transaction.budget?.id
        groupID = transaction.group?.id
        receiptFilename = transaction.receiptFilename
        receiptData = transaction.receiptData
        receiptFile = transaction.receiptFilename.flatMap(TransactionReceiptService.data(for:))
        fixedCostID = transaction.fixedCostID
        fixedCostOccurrenceDate = transaction.fixedCostOccurrenceDate
        fixedCostBookingAutomatic = transaction.fixedCostBookingAutomatic
        savingsGoalCoveredAmount = transaction.savingsGoalCoveredAmount
        savingsGoalID = transaction.savingsGoalID
        savingsContributionID = transaction.savingsContributionID
        savingsGoalOccurrenceDate = transaction.savingsGoalOccurrenceDate
        roundUpOriginalAmount = transaction.roundUpOriginalAmount
        roundUpSavingsContributionID = transaction.roundUpSavingsContributionID
        createdAt = transaction.createdAt
    }
}

extension SwiftDataTransactionRepository {
    /// Brings a deleted booking back with everything that hung on it.
    ///
    /// The sync keeps a deleted ID deleted, so the booking returns under a new
    /// one, as after a move to another area. A fixed cost booked by hand is the
    /// exception: its ID follows from the date, and the sync brings it back.
    func restore(_ deleted: DeletedTransaction) throws {
        guard deleted.canBeUndone else { return }
        do {
            let keepsID = deleted.fixedCostBookingAutomatic == false
            // Derived from the old one, so a second call finds the booking.
            let id = keepsID ? deleted.id : DeterministicID.uuid(for: "restored|" + deleted.id.uuidString)
            guard try !isBookedAgain(deleted, restoredAs: id) else { return }

            let transaction = Transaction(
                title: deleted.title,
                amount: deleted.amount,
                date: deleted.date,
                note: deleted.note,
                budget: try budget(deleted.budgetID),
                group: try group(deleted.groupID)
            )
            transaction.id = id
            transaction.typeRawValue = deleted.typeRawValue
            transaction.receiptFilename = deleted.receiptFilename
            transaction.receiptData = deleted.receiptData
            transaction.receiptRecordName = deleted.receiptFilename != nil || deleted.receiptData != nil
                ? "receipt-\(transaction.id.uuidString)"
                : nil
            transaction.fixedCostID = deleted.fixedCostID
            transaction.fixedCostOccurrenceDate = deleted.fixedCostOccurrenceDate
            transaction.fixedCostBookingAutomatic = deleted.fixedCostBookingAutomatic
            transaction.savingsGoalCoveredAmount = deleted.savingsGoalCoveredAmount
            transaction.savingsGoalID = deleted.savingsGoalID
            transaction.savingsGoalOccurrenceDate = deleted.savingsGoalOccurrenceDate
            transaction.roundUpOriginalAmount = deleted.roundUpOriginalAmount
            transaction.createdAt = deleted.createdAt
            modelContext.insert(transaction)

            for old in deleted.contributions {
                guard let goal = try savingsGoal(old.goalID) else { continue }
                let contribution = SavingsContribution(
                    amount: old.amount,
                    date: old.date,
                    note: old.note,
                    automatic: old.automatic,
                    occurrenceDate: old.occurrenceDate,
                    goal: goal
                )
                if old.id == deleted.roundUpSavingsContributionID {
                    contribution.id = keepsID ? old.id : TransactionRoundUpService.contributionID(for: transaction)
                    transaction.roundUpSavingsContributionID = contribution.id
                } else {
                    if keepsID { contribution.id = old.id }
                    transaction.savingsContributionID = contribution.id
                }
                contribution.transactionID = old.transactionID == nil ? nil : transaction.id
                modelContext.insert(contribution)
            }

            try undoSkips(of: deleted)
            try modelContext.save()
        } catch {
            modelContext.rollback()
            throw error
        }
        restoreReceiptFile(of: deleted)
    }

    /// Booked anew in the meantime, by hand or from another device.
    private func isBookedAgain(_ deleted: DeletedTransaction, restoredAs id: UUID) throws -> Bool {
        if try modelContext.fetchCount(FetchDescriptor<Transaction>(predicate: #Predicate { $0.id == id })) > 0 {
            return true
        }
        guard let costID: UUID? = deleted.fixedCostID, let costID,
              let occurrence = deleted.fixedCostOccurrenceDate else { return false }
        let day = SkippedOccurrences.key(for: occurrence)
        return try modelContext.fetch(
            FetchDescriptor<Transaction>(predicate: #Predicate { $0.fixedCostID == costID })
        ).contains {
            $0.fixedCostOccurrenceDate.map { SkippedOccurrences.key(for: $0) } == day
        }
    }

    private func undoSkips(of deleted: DeletedTransaction) throws {
        if let skip = deleted.skippedFixedCost, let cost = try fixedCost(skip.ownerID) {
            cost.skippedOccurrences = SkippedOccurrences.removing(skip.day, from: cost.skippedOccurrences)
            cost.updatedAt = .now
        }
        if let plan = deleted.reopenedPlan, let cost = try fixedCost(plan.fixedCostID),
           cost.configurationEffectiveDate == plan.current {
            cost.configurationEffectiveDate = plan.previous
            cost.updatedAt = .now
        }
    }

    private func restoreReceiptFile(of deleted: DeletedTransaction) {
        guard let filename = deleted.receiptFilename, let data = deleted.receiptFile,
              let url = TransactionReceiptService.url(for: filename),
              !FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            // The bytes travel in the booking; the file is only a copy.
            AppLogger.persistence.error("Belegdatei konnte nicht zurückgelegt werden: \(error)")
        }
    }

    private func budget(_ id: UUID?) throws -> Budget? {
        guard let id else { return nil }
        return try modelContext.fetch(FetchDescriptor<Budget>(predicate: #Predicate { $0.id == id })).first
    }

    private func group(_ id: UUID?) throws -> BudgetGroup? {
        guard let id else { return nil }
        return try modelContext.fetch(FetchDescriptor<BudgetGroup>(predicate: #Predicate { $0.id == id })).first
    }

    func fixedCost(_ id: UUID?) throws -> FixedCost? {
        guard let id else { return nil }
        return try modelContext.fetch(FetchDescriptor<FixedCost>(predicate: #Predicate { $0.id == id })).first
    }

    func savingsGoal(_ id: UUID?) throws -> SavingsGoal? {
        guard let id else { return nil }
        return try modelContext.fetch(FetchDescriptor<SavingsGoal>(predicate: #Predicate { $0.id == id })).first
    }
}
