import Foundation
import SwiftData

enum TransactionRoundUpService {
    static let reserveName = "Aufrundungs-Rücklage"

    /// Switches round-up on for bookings made from now on. Existing bookings
    /// keep their amounts: switching on must not change the past.
    static func enable(
        for group: BudgetGroup,
        savingsGoals: [SavingsGoal],
        modelContext: ModelContext
    ) {
        guard !group.roundUpTransactionsEnabled else { return }
        let reserve = reserve(
            for: group,
            in: savingsGoals,
            modelContext: modelContext
        )
        group.roundUpTransactionsEnabled = true
        group.roundUpReserveID = reserve.id
        group.updatedAt = .now
    }

    /// Switches round-up off. Bookings rounded so far and their savings in
    /// the reserve stay as they are.
    static func disable(for group: BudgetGroup) {
        guard group.roundUpTransactionsEnabled else { return }
        group.roundUpTransactionsEnabled = false
        group.updatedAt = .now
    }

    /// Round-up is for expenses a person enters by hand. A booking that comes
    /// from a fixed cost or a savings goal is left alone entirely, also one
    /// that was rounded earlier: neither rounded again nor taken back.
    static func isExcluded(_ transaction: Transaction) -> Bool {
        transaction.fixedCostID != nil || transaction.savingsGoalID != nil
    }

    /// Whether a booking was rounded before, so a repair may touch it.
    /// Bookings from before round-up was switched on carry neither mark.
    static func wasRoundedUp(_ transaction: Transaction) -> Bool {
        transaction.roundUpOriginalAmount != nil
            || transaction.roundUpSavingsContributionID != nil
    }

    static func applyIfNeeded(
        to transaction: Transaction,
        group: BudgetGroup?,
        savingsGoals: [SavingsGoal],
        contributions: [SavingsContribution],
        modelContext: ModelContext,
        persistImmediately: Bool = true
    ) throws {
        guard let group,
              group.roundUpTransactionsEnabled,
              !isExcluded(transaction),
              transaction.effectiveGroup === group else {
            return
        }
        let reserve = reserve(
            for: group,
            in: savingsGoals,
            modelContext: modelContext
        )
        let deletedContributionID = try apply(
            to: transaction,
            reserve: reserve,
            contributions: contributions,
            modelContext: modelContext
        )
        guard persistImmediately, modelContext.hasChanges else { return }
        let deletedIDs = deletedContributionID.map { [$0] } ?? []
        prepareDeletions(deletedIDs, groupID: group.id, modelContext: modelContext)
        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            throw error
        }
        finalizeDeletions(deletedIDs, groupID: group.id)
    }

    static func applyAllIfNeeded(
        transactions: [Transaction],
        groups: [BudgetGroup],
        savingsGoals: [SavingsGoal],
        contributions: [SavingsContribution],
        modelContext: ModelContext
    ) throws {
        var reservesByGroupID: [UUID: SavingsGoal] = [:]
        var deletedContributionIDsByGroupID: [UUID: [UUID]] = [:]

        // Only bookings that were rounded before are kept in line. New
        // bookings are rounded when they are saved; older ones stay untouched.
        for transaction in transactions where wasRoundedUp(transaction) && !isExcluded(transaction) {
            let group = transaction.effectiveGroup
            guard let group,
                  group.roundUpTransactionsEnabled,
                  groups.contains(where: { $0 === group }) else {
                continue
            }

            let reserve = reservesByGroupID[group.id] ?? reserve(
                for: group,
                in: savingsGoals,
                modelContext: modelContext
            )
            reservesByGroupID[group.id] = reserve

            if let deletedContributionID = try apply(
                to: transaction,
                reserve: reserve,
                contributions: contributions,
                modelContext: modelContext
            ) {
                deletedContributionIDsByGroupID[group.id, default: []]
                    .append(deletedContributionID)
            }
        }
        guard modelContext.hasChanges else { return }
        for (groupID, ids) in deletedContributionIDsByGroupID {
            prepareDeletions(ids, groupID: groupID, modelContext: modelContext)
        }
        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            throw error
        }
        for (groupID, ids) in deletedContributionIDsByGroupID {
            finalizeDeletions(ids, groupID: groupID)
        }
    }

    private static func prepareDeletions(_ ids: [UUID], groupID: UUID, modelContext: ModelContext) {
        for id in ids {
            CloudKitSharedAreaService.prepareDeletion(
                key: id.uuidString,
                kind: .contribution,
                groupID: groupID,
                modelContext: modelContext
            )
        }
    }

    private static func finalizeDeletions(_ ids: [UUID], groupID: UUID) {
        for id in ids {
            CloudKitSharedAreaService.finalizeDeletion(
                key: id.uuidString,
                kind: .contribution,
                groupID: groupID
            )
        }
    }

    private static func apply(
        to transaction: Transaction,
        reserve: SavingsGoal,
        contributions: [SavingsContribution],
        modelContext: ModelContext
    ) throws -> UUID? {
        // Round spending only. Income and refunds must retain their exact amount.
        guard transaction.type == .expense,
              transaction.savingsGoalID == nil else {
            // No longer a rounded expense: the original amount of the old
            // round-up goes with its reserve contribution. The amount stays
            // as it is.
            if transaction.roundUpOriginalAmount != nil {
                transaction.roundUpOriginalAmount = nil
                transaction.updatedAt = .now
            }
            return removeExistingContribution(
                from: transaction,
                contributions: contributions,
                modelContext: modelContext
            )
        }

        var originalAmount = transaction.roundUpOriginalAmount ?? transaction.amount
        guard originalAmount > 0 else { return nil }

        var roundedAmount = Decimal.zero
        NSDecimalRound(&roundedAmount, &originalAmount, 0, .up)
        let difference = roundedAmount - originalAmount

        // Only write when something actually changes. This runs on every app
        // start and foreground; unconditional writes would bump `updatedAt`
        // on every round-up transaction each time, trigger a CloudKit export
        // and let this device override the other participant's newer edits.
        let newOriginalAmount: Decimal? = difference > 0 ? originalAmount : nil
        if transaction.amount != roundedAmount
            || transaction.roundUpOriginalAmount != newOriginalAmount {
            transaction.amount = roundedAmount
            transaction.roundUpOriginalAmount = newOriginalAmount
            transaction.updatedAt = .now
        }

        guard difference > 0 else {
            return removeExistingContribution(
                from: transaction,
                contributions: contributions,
                modelContext: modelContext
            )
        }

        let note = "Aufrundung für \(transaction.title)"
        // The same booking gets the same ID on every device, so two devices
        // that round it up (for example an automatic fixed-cost booking made
        // offline on both) do not leave two contributions in the reserve.
        let contributionID = contributionID(for: transaction)
        let existing = transaction.roundUpSavingsContributionID
            .flatMap { id in contributions.first(where: { $0.id == id }) }
            ?? contributions.first(where: { $0.id == contributionID })
        if let existing {
            transaction.roundUpSavingsContributionID = existing.id
            if existing.amount != difference
                || existing.date != transaction.date
                || existing.note != note
                || existing.goal !== reserve {
                existing.amount = difference
                existing.date = transaction.date
                existing.updatedAt = .now
                existing.note = note
                existing.goal = reserve
            }
        } else {
            let contribution = SavingsContribution(
                amount: difference,
                date: transaction.date,
                note: note,
                automatic: true,
                occurrenceDate: transaction.date,
                goal: reserve
            )
            contribution.id = contributionID
            contribution.transactionID = transaction.id
            transaction.roundUpSavingsContributionID = contribution.id
            modelContext.insert(contribution)
        }

        return nil
    }

    /// The ID of the reserve contribution of a rounded booking.
    static func contributionID(for transaction: Transaction) -> UUID {
        DeterministicID.uuid(for: "roundup-contribution|" + transaction.id.uuidString)
    }

    private static func removeExistingContribution(
        from transaction: Transaction,
        contributions: [SavingsContribution],
        modelContext: ModelContext
    ) -> UUID? {
        guard let contributionID = transaction.roundUpSavingsContributionID,
              let contribution = contributions.first(where: { $0.id == contributionID }) else {
            transaction.roundUpSavingsContributionID = nil
            return nil
        }
        modelContext.delete(contribution)
        transaction.roundUpSavingsContributionID = nil
        return contribution.id
    }

    private static func reserve(
        for group: BudgetGroup,
        in savingsGoals: [SavingsGoal],
        modelContext: ModelContext
    ) -> SavingsGoal {
        if let reserveID = group.roundUpReserveID,
           let existing = savingsGoals.first(where: { $0.id == reserveID }) {
            return existing
        }

        if let existing = savingsGoals.first(where: {
            !$0.isArchived && $0.type == .reserve && $0.group === group && $0.name == reserveName
        }) {
            group.roundUpReserveID = existing.id
            return existing
        }

        let created = SavingsGoal(
            name: reserveName,
            type: .reserve,
            group: group
        )
        created.note = "Automatisch gesammelte Rundungsdifferenzen"
        modelContext.insert(created)
        group.roundUpReserveID = created.id
        return created
    }
}
