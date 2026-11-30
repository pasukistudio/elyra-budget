import Foundation
import SwiftData
import os

/// The values a user can edit on a budget. `limit` 0 means no limit.
struct BudgetDraft {
    var name: String
    var iconName: String
    var iconColorHex: String
    var limit: Decimal
    var includesFixedCosts: Bool
    var group: BudgetGroup?
}

/// All writes to budgets. Views depend on this instead of `ModelContext` so
/// the storage behind it can be replaced later.
@MainActor
protocol BudgetRepository {
    /// Creates a budget, or updates `existing`.
    func save(_ draft: BudgetDraft, to existing: Budget?) throws
    /// Stores the position of each budget in `budgets` as its sort order.
    func reorder(_ budgets: [Budget]) throws
    /// `remaining` are renumbered in the same save.
    func archive(_ budget: Budget, remaining: [Budget]) throws
    func restore(_ budget: Budget, sortOrder: Int) throws
    func delete(_ budget: Budget, remaining: [Budget]) throws
}

@MainActor
struct SwiftDataBudgetRepository: BudgetRepository {
    let modelContext: ModelContext

    func save(_ draft: BudgetDraft, to existing: Budget?) throws {
        let value = existing ?? Budget(
            name: draft.name,
            iconName: draft.iconName,
            iconColorHex: draft.iconColorHex,
            limit: draft.limit,
            includesFixedCosts: draft.includesFixedCosts
        )
        if existing != nil {
            value.name = draft.name
            value.iconName = draft.iconName
            value.iconColorHex = draft.iconColorHex
            value.limit = draft.limit
            value.includesFixedCosts = draft.includesFixedCosts
            value.updatedAt = .now
        }
        value.group = draft.group
        if existing == nil { modelContext.insert(value) }
        try saveOrRollback()
    }

    func reorder(_ budgets: [Budget]) throws {
        renumber(budgets)
        try saveOrRollback()
    }

    func archive(_ budget: Budget, remaining: [Budget] = []) throws {
        budget.isArchived = true
        budget.updatedAt = .now
        renumber(remaining)
        try saveOrRollback()
    }

    func restore(_ budget: Budget, sortOrder: Int) throws {
        budget.isArchived = false
        budget.sortOrder = sortOrder
        budget.updatedAt = .now
        try saveOrRollback()
    }

    func delete(_ budget: Budget, remaining: [Budget] = []) throws {
        let groupID = budget.group?.id
        let key = budget.id.uuidString
        modelContext.delete(budget)
        renumber(remaining)
        if let groupID {
            CloudKitSharedAreaService.prepareDeletion(
                key: key, kind: .budget, groupID: groupID, modelContext: modelContext
            )
        }
        try saveOrRollback()
        if let groupID {
            CloudKitSharedAreaService.finalizeDeletion(key: key, kind: .budget, groupID: groupID)
        }
    }

    private func renumber(_ budgets: [Budget]) {
        for (index, budget) in budgets.enumerated() {
            budget.sortOrder = index
            budget.updatedAt = .now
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
