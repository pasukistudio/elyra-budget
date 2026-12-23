import Foundation
import SwiftData

/// The values a user can edit on a budget. `limit` 0 means no limit.
struct BudgetDraft {
    var name: String
    var iconName: String
    var iconColorHex: String
    var limit: Decimal
    var includesFixedCosts: Bool
    var group: BudgetGroup?
}

enum BudgetError: Error {
    /// Bookings, fixed costs or savings goals still point to the budget.
    case inUse
}

/// All writes to budgets. Views depend on this instead of `ModelContext` so
/// the storage behind it can be replaced later.
@MainActor
protocol BudgetRepository {
    /// Creates a budget, or updates `existing`.
    func save(_ draft: BudgetDraft, to existing: Budget?) throws
    /// Stores the position of each budget in `budgets` as its sort order.
    func reorder(_ budgets: [Budget]) throws
    /// Ends the budget without touching earlier months. With no booking in the
    /// current month it is gone from this month on, otherwise from the next
    /// one. `remaining` are renumbered in the same save.
    func archive(_ budget: Budget, remaining: [Budget]) throws
    /// Brings an ended budget back from the current month on; the months in
    /// between stay as they were.
    func restore(_ budget: Budget, sortOrder: Int) throws
    /// An ended budget of the area with this name, ignoring case and spaces.
    func archivedBudget(named name: String, in group: BudgetGroup?) throws -> Budget?
    /// Deletes for the person. A budget that was never used goes for good; a
    /// used one is ended and hidden, so earlier months stay as they were.
    func remove(_ budget: Budget, remaining: [Budget]) throws
    /// Removes hidden budgets nothing points to any more.
    func purgeHidden() throws
    /// Only for a budget that was never used, else throws `BudgetError.inUse`.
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
            value.pinArchiveDate()
            value.name = draft.name
            value.iconName = draft.iconName
            value.iconColorHex = draft.iconColorHex
            value.changeLimit(to: draft.limit)
            value.includesFixedCosts = draft.includesFixedCosts
            value.updatedAt = .now
        }
        value.group = draft.group
        if existing == nil {
            // It has no limit in the months before it was made.
            value.limitHistory = BudgetLimits.starting(
                with: draft.limit, month: BudgetPauses.monthNumber(of: .now)
            )
            modelContext.insert(value)
        }
        try modelContext.saveOrRollback()
    }

    func reorder(_ budgets: [Budget]) throws {
        renumber(budgets)
        try modelContext.saveOrRollback()
    }

    func archive(_ budget: Budget, remaining: [Budget] = []) throws {
        try archive(budget, remaining: remaining, now: .now, calendar: .autoupdatingCurrent)
    }

    func archive(_ budget: Budget, remaining: [Budget], now: Date, calendar: Calendar) throws {
        guard !budget.isArchived else { return }
        budget.isArchived = true
        if budget.transactions(in: now, calendar: calendar).isEmpty,
           let monthStart = calendar.dateInterval(of: .month, for: now)?.start,
           let before = calendar.date(byAdding: .month, value: -1, to: monthStart),
           let middle = calendar.date(byAdding: .day, value: 14, to: before) {
            // Not even this month: it counts up to the month before. The
            // middle of that month stays on the right side in any time zone.
            budget.archivedAt = middle
        } else {
            budget.archivedAt = now
        }
        budget.updatedAt = now
        renumber(remaining)
        try modelContext.saveOrRollback()
    }

    func restore(_ budget: Budget, sortOrder: Int) throws {
        try restore(budget, sortOrder: sortOrder, now: .now, calendar: .autoupdatingCurrent)
    }

    func restore(_ budget: Budget, sortOrder: Int, now: Date, calendar: Calendar) throws {
        if budget.isArchived {
            budget.pausedPeriods = BudgetPauses.adding(
                from: BudgetPauses.monthNumber(of: budget.archivedAt ?? budget.updatedAt, calendar: calendar) + 1,
                until: BudgetPauses.monthNumber(of: now, calendar: calendar),
                to: budget.pausedPeriods
            )
        }
        budget.isArchived = false
        budget.isHidden = false
        budget.archivedAt = nil
        budget.sortOrder = sortOrder
        budget.updatedAt = now
        try modelContext.saveOrRollback()
    }

    func remove(_ budget: Budget, remaining: [Budget] = []) throws {
        guard !budget.isHidden else { return }
        if !budget.isUsed {
            try delete(budget, remaining: remaining)
            return
        }
        if !budget.isArchived {
            try archive(budget, remaining: remaining)
        }
        budget.pinArchiveDate()
        budget.isHidden = true
        budget.updatedAt = .now
        try modelContext.saveOrRollback()
    }

    /// Hidden budgets nothing points to any more can go for good.
    func purgeHidden() throws {
        let unused = try modelContext.fetch(FetchDescriptor<Budget>()).filter { $0.isHidden && !$0.isUsed }
        guard !unused.isEmpty else { return }
        unused.forEach(modelContext.delete)
        try modelContext.saveOrRollback()
    }

    func archivedBudget(named name: String, in group: BudgetGroup?) throws -> Budget? {
        let wanted = Self.normalized(name)
        guard !wanted.isEmpty else { return nil }
        return try modelContext.fetch(FetchDescriptor<Budget>())
            .filter { $0.isArchived && !$0.isHidden && $0.group?.id == group?.id && Self.normalized($0.name) == wanted }
            .max { ($0.archivedAt ?? $0.updatedAt) < ($1.archivedAt ?? $1.updatedAt) }
    }

    private static func normalized(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    func delete(_ budget: Budget, remaining: [Budget] = []) throws {
        guard !budget.isUsed else { throw BudgetError.inUse }
        modelContext.delete(budget)
        renumber(remaining)
        try modelContext.saveOrRollback()
    }

    private func renumber(_ budgets: [Budget]) {
        for (index, budget) in budgets.enumerated() {
            budget.sortOrder = index
            budget.updatedAt = .now
        }
    }

}
