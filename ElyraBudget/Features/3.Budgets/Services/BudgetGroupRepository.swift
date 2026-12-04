import Foundation
import SwiftData
import os

/// The values a user can edit on a budget area.
struct BudgetGroupDraft {
    var name: String
    var iconName: String
    var iconColorHex: String
    var standardMonthlyBudget: Decimal
    var greenBudgetThreshold: Int
    var orangeBudgetThreshold: Int
    /// First day of the month `monthlyOverride` applies to.
    var monthStart: Date
    /// `nil` means the standard budget applies in that month.
    var monthlyOverride: Decimal?
    var roundUpTransactionsEnabled: Bool
}

/// Data needed when round-up is switched on. Existing bookings are not
/// rounded afterwards, so only the reserve has to be found.
struct RoundUpActivationContext {
    var savingsGoals: [SavingsGoal]
}

enum BudgetGroupRepositoryError: Error {
    /// The personal area is never archived or deleted.
    case personalAreaStays
}

extension BudgetGroup {
    /// The personal area as the app creates it.
    static func personal() -> BudgetGroup {
        BudgetGroup(name: "Persönlich", iconName: "person.fill", iconColorHex: BrandColor.lightHex, sortOrder: 0)
    }

    /// "Persönlich" stays for good. Only a surplus second one, or the copy of
    /// someone else's iCloud area of that name, can go.
    @MainActor
    static func isPermanent(_ group: BudgetGroup, among all: [BudgetGroup]) -> Bool {
        group.isPersonal
            && !all.contains { $0.id != group.id && $0.isPersonal && !$0.isArchived }
            && !(CloudKitSharedAreaService.isShared(groupID: group.id)
                 && !CloudKitSharedAreaService.isSharedAreaOwner(groupID: group.id))
    }
}

/// All writes to budget areas. Views depend on this instead of `ModelContext`
/// so the storage behind it can be replaced later.
@MainActor
protocol BudgetGroupRepository {
    /// Creates an area, or updates `existing`.
    @discardableResult
    func save(
        _ draft: BudgetGroupDraft,
        to existing: BudgetGroup?,
        roundUp: RoundUpActivationContext
    ) throws -> BudgetGroup
    func setMonthlyBudgets(_ amounts: [(group: BudgetGroup, amount: Decimal)], month: Date) throws
    func reorder(_ groups: [BudgetGroup]) throws
    func archive(_ group: BudgetGroup) throws
    func restore(_ group: BudgetGroup, sortOrder: Int) throws
    /// Deletes the area with everything in it, including a shared copy that
    /// this account owns.
    func delete(_ group: BudgetGroup) throws
}

@MainActor
struct SwiftDataBudgetGroupRepository: BudgetGroupRepository {
    let modelContext: ModelContext

    @discardableResult
    func save(
        _ draft: BudgetGroupDraft,
        to existing: BudgetGroup?,
        roundUp: RoundUpActivationContext
    ) throws -> BudgetGroup {
        let value = existing ?? BudgetGroup()
        value.name = draft.name
        value.iconName = draft.iconName
        value.iconColorHex = draft.iconColorHex
        value.updatedAt = .now
        value.standardMonthlyBudget = draft.standardMonthlyBudget
        value.greenBudgetThreshold = draft.greenBudgetThreshold
        value.orangeBudgetThreshold = draft.orangeBudgetThreshold
        if existing == nil {
            value.sortOrder = 0
            modelContext.insert(value)
        }

        var deletedAllocationKey: String?
        if let amount = draft.monthlyOverride {
            if let allocation = value.monthlyAllocation(for: draft.monthStart) {
                allocation.amount = amount
                allocation.updatedAt = .now
            } else {
                insertAllocation(month: draft.monthStart, amount: amount, group: value)
            }
        } else if let allocation = value.monthlyAllocation(for: draft.monthStart) {
            deletedAllocationKey = CloudKitSharedAreaService.allocationKey(for: allocation.monthStart)
            modelContext.delete(allocation)
        }

        if draft.roundUpTransactionsEnabled {
            TransactionRoundUpService.enable(
                for: value,
                savingsGoals: roundUp.savingsGoals,
                modelContext: modelContext
            )
        } else {
            TransactionRoundUpService.disable(for: value)
        }

        if let deletedAllocationKey {
            CloudKitSharedAreaService.prepareDeletion(
                key: deletedAllocationKey, kind: .allocation,
                groupID: value.id, modelContext: modelContext
            )
        }
        try saveOrRollback()
        if let deletedAllocationKey {
            CloudKitSharedAreaService.finalizeDeletion(
                key: deletedAllocationKey, kind: .allocation, groupID: value.id
            )
        }
        return value
    }

    /// The date a new month value is stored with: noon UTC on the first,
    /// as shared areas store it. Midnight in one time zone is still the
    /// previous month in another, so the value would move with the clock.
    static func storedMonthStart(for month: Date, calendar: Calendar = .current) -> Date {
        CloudKitSharedAreaService.canonicalMonthStart(
            for: CloudKitSharedAreaService.monthKey(for: month, calendar: calendar)
        ) ?? month
    }

    private func insertAllocation(month: Date, amount: Decimal, group: BudgetGroup) {
        let allocation = BudgetGroupMonthlyAllocation(monthStart: month, amount: amount, group: group)
        allocation.monthStart = Self.storedMonthStart(for: month)
        modelContext.insert(allocation)
    }

    /// Sets the budget of one month. An amount equal to the standard budget
    /// is not kept as a value of its own, so the month keeps following the
    /// standard when that changes later.
    func setMonthlyBudgets(_ amounts: [(group: BudgetGroup, amount: Decimal)], month: Date) throws {
        var deleted: [(key: String, groupID: UUID)] = []
        for (group, amount) in amounts {
            let allocation = group.monthlyAllocation(for: month)
            if amount == group.standardMonthlyBudget {
                guard let allocation else { continue }
                deleted.append((CloudKitSharedAreaService.allocationKey(for: allocation.monthStart), group.id))
                modelContext.delete(allocation)
            } else if let allocation {
                guard allocation.amount != amount else { continue }
                allocation.amount = amount
                allocation.updatedAt = .now
            } else {
                insertAllocation(month: month, amount: amount, group: group)
            }
            group.updatedAt = .now
        }
        for item in deleted {
            CloudKitSharedAreaService.prepareDeletion(
                key: item.key, kind: .allocation, groupID: item.groupID, modelContext: modelContext
            )
        }
        try saveOrRollback()
        for item in deleted {
            CloudKitSharedAreaService.finalizeDeletion(key: item.key, kind: .allocation, groupID: item.groupID)
        }
    }

    func reorder(_ groups: [BudgetGroup]) throws {
        for (index, group) in groups.enumerated() {
            group.sortOrder = index
            group.updatedAt = .now
        }
        try saveOrRollback()
    }

    func archive(_ group: BudgetGroup) throws {
        try keepPersonalArea(group)
        group.isArchived = true
        group.updatedAt = .now
        try saveOrRollback()
    }

    func restore(_ group: BudgetGroup, sortOrder: Int) throws {
        group.isArchived = false
        group.sortOrder = sortOrder
        group.updatedAt = .now
        try saveOrRollback()
    }

    func delete(_ group: BudgetGroup) throws {
        try keepPersonalArea(group)
        let groupID = group.id
        let allocations = group.monthlyAllocations ?? []
        let budgets = group.budgets ?? []
        let fixedCosts = group.fixedCosts ?? []
        let savingsGoals = group.savingsGoals ?? []
        let contributions = savingsGoals.flatMap { $0.contributions ?? [] }
        let transactions = group.transactions ?? []

        var records: [(String, SharedBudgetAreaRecordKind)] = []
        records += allocations.map {
            (CloudKitSharedAreaService.allocationKey(for: $0.monthStart), .allocation)
        }
        records += budgets.map { ($0.id.uuidString, .budget) }
        records += fixedCosts.map { ($0.id.uuidString, .fixedCost) }
        records += savingsGoals.map { ($0.id.uuidString, .savingsGoal) }
        records += contributions.map { ($0.id.uuidString, .contribution) }
        records += transactions.map { ($0.id.uuidString, .transaction) }

        allocations.forEach(modelContext.delete)
        contributions.forEach(modelContext.delete)
        budgets.forEach(modelContext.delete)
        fixedCosts.forEach(modelContext.delete)
        savingsGoals.forEach(modelContext.delete)
        transactions.forEach(modelContext.delete)
        modelContext.delete(group)

        for (key, kind) in records {
            CloudKitSharedAreaService.prepareDeletion(
                key: key, kind: kind, groupID: groupID, modelContext: modelContext
            )
        }
        try saveOrRollback()
        for (key, kind) in records {
            CloudKitSharedAreaService.finalizeDeletion(key: key, kind: kind, groupID: groupID)
        }
        // After the switch to the account, what iCloud holds stays there.
        if !AppRuntimeConfiguration.isAccountSwitched,
           CloudKitSharedAreaService.isShared(groupID: groupID) {
            CloudKitSharedAreaService.suppressSharedArea(groupID: groupID)
            Task {
                do {
                    try await CloudKitSharedAreaService.deleteSharedArea(groupID: groupID)
                } catch {
                    AppLogger.persistence.error(
                        "Geteilter Budgetbereich konnte nicht aus CloudKit gelöscht werden: \(error.localizedDescription)"
                    )
                }
            }
        }
    }

    private func keepPersonalArea(_ group: BudgetGroup) throws {
        let all = try modelContext.fetch(FetchDescriptor<BudgetGroup>())
        if BudgetGroup.isPermanent(group, among: all) {
            throw BudgetGroupRepositoryError.personalAreaStays
        }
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
