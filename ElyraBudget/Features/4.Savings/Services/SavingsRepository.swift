import Foundation
import SwiftData

/// The values a user can edit on a savings goal or reserve.
struct SavingsGoalDraft {
    var name: String
    var type: SavingsGoalType
    var iconName: String
    var iconColorHex: String
    var targetAmount: Decimal?
    var targetDate: Date?
    var contributionAmount: Decimal?
    var frequency: SavingsFrequency
    var schedule: SavingsSchedule
    var anchorDate: Date
    var automaticBooking: Bool
    var note: String
    var budget: Budget?
    var fixedCost: FixedCost?
    var group: BudgetGroup?
}

/// A manual deposit into or withdrawal from a savings goal.
struct SavingsContributionDraft {
    var amount: Decimal
    var isDeposit: Bool
    var date: Date
    var note: String
    var budget: Budget?
    var group: BudgetGroup?
}

/// All writes to savings goals. Views depend on this instead of
/// `ModelContext` so the storage behind it can be replaced later.
@MainActor
protocol SavingsRepository {
    /// Creates a goal, or updates `existing`.
    @discardableResult
    func save(_ draft: SavingsGoalDraft, to existing: SavingsGoal?) throws -> SavingsGoal
    /// Stores the position of each goal in `goals` as its sort order.
    func reorder(_ goals: [SavingsGoal]) throws
    func setArchived(_ isArchived: Bool, for goal: SavingsGoal) throws
    /// Goals without a target amount are reserves.
    func migrateLegacyGoals(_ goals: [SavingsGoal]) throws
    /// Deletes the goal and its contributions; transactions stay.
    func delete(_ goal: SavingsGoal) throws
    /// Books the contribution together with its matching transaction.
    func add(_ draft: SavingsContributionDraft, to goal: SavingsGoal) throws
    func processAutomaticBookings(for goal: SavingsGoal, transactions: [Transaction]) throws
}

@MainActor
struct SwiftDataSavingsRepository: SavingsRepository {
    let modelContext: ModelContext
    var calendar: Calendar = .autoupdatingCurrent

    @discardableResult
    func save(_ draft: SavingsGoalDraft, to existing: SavingsGoal?) throws -> SavingsGoal {
        let value = existing ?? SavingsGoal()
        let isGoal = draft.type == .goal
        value.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        value.type = draft.type
        value.iconName = draft.iconName
        value.iconColorHex = draft.iconColorHex
        value.targetAmount = isGoal ? abs(draft.targetAmount ?? 0) : nil
        value.targetDate = isGoal ? draft.targetDate.map { calendar.startOfDay(for: $0) } : nil
        value.contributionAmount = abs(draft.contributionAmount ?? 0)
        value.frequency = draft.frequency
        value.schedule = draft.schedule
        value.anchorDate = calendar.startOfDay(for: draft.anchorDate)
        value.dayOfMonth = min(max(calendar.component(.day, from: draft.anchorDate), 1), 31)
        value.automaticBooking = draft.automaticBooking
        value.note = draft.note
        value.budget = draft.budget
        value.fixedCost = isGoal ? draft.fixedCost : nil
        value.group = draft.group
        value.updatedAt = .now
        if existing == nil { modelContext.insert(value) }
        try saveOrRollback()
        return value
    }

    func reorder(_ goals: [SavingsGoal]) throws {
        for (index, goal) in goals.enumerated() {
            goal.sortOrder = index
            goal.updatedAt = .now
        }
        try saveOrRollback()
    }

    func setArchived(_ isArchived: Bool, for goal: SavingsGoal) throws {
        goal.isArchived = isArchived
        goal.updatedAt = .now
        try saveOrRollback()
    }

    func migrateLegacyGoals(_ goals: [SavingsGoal]) throws {
        let legacyGoals = goals.filter { $0.type == .goal && $0.targetAmount == nil }
        guard !legacyGoals.isEmpty else { return }
        for goal in legacyGoals {
            goal.type = .reserve
            goal.updatedAt = .now
        }
        try saveOrRollback()
    }

    func delete(_ goal: SavingsGoal) throws {
        let groupID = goal.group?.id
        let goalKey = goal.id.uuidString
        let contributionKeys = (goal.contributions ?? []).map(\.id.uuidString)
        do {
            try SavingsGoalDeletionService.detachTransactions(for: goal, modelContext: modelContext)
        } catch {
            modelContext.rollback()
            throw error
        }
        modelContext.delete(goal)
        if let groupID {
            CloudKitSharedAreaService.prepareDeletion(
                key: goalKey, kind: .savingsGoal, groupID: groupID, modelContext: modelContext
            )
            for key in contributionKeys {
                CloudKitSharedAreaService.prepareDeletion(
                    key: key, kind: .contribution, groupID: groupID, modelContext: modelContext
                )
            }
        }
        try saveOrRollback()
        if let groupID {
            CloudKitSharedAreaService.finalizeDeletion(key: goalKey, kind: .savingsGoal, groupID: groupID)
            for key in contributionKeys {
                CloudKitSharedAreaService.finalizeDeletion(key: key, kind: .contribution, groupID: groupID)
            }
        }
    }

    func add(_ draft: SavingsContributionDraft, to goal: SavingsGoal) throws {
        if goal.group == nil {
            goal.group = draft.group
        }
        let contribution = SavingsContribution(
            amount: draft.isDeposit ? draft.amount : -draft.amount,
            date: draft.date,
            note: draft.note,
            goal: goal
        )
        let transaction = Transaction(
            title: goal.name,
            amount: draft.amount,
            date: draft.date,
            note: draft.note.isEmpty ? goal.note : draft.note,
            // A withdrawal returns money from the savings pot to the chosen
            // budget. Recording it as a refund prevents it from being counted
            // as a second expense after the original deposit.
            type: draft.isDeposit ? .expense : .refund,
            budget: draft.budget,
            group: draft.group
        )
        transaction.savingsGoalID = goal.id
        transaction.savingsContributionID = contribution.id
        contribution.transactionID = transaction.id
        modelContext.insert(contribution)
        modelContext.insert(transaction)
        try saveOrRollback()
    }

    func processAutomaticBookings(for goal: SavingsGoal, transactions: [Transaction]) throws {
        try SavingsGoalScheduler.processAutomaticBookings(
            goals: [goal],
            transactions: transactions,
            modelContext: modelContext
        )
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
