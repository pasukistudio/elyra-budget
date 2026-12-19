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
    /// ISO code of the area's currency. Nil keeps what the area has, or takes
    /// the person's default for a new one.
    var currencyRawValue: String? = nil
    /// True leaves the standard budget and the month value as they are: the
    /// monthly budget editor changes them, not the area editor.
    var keepsMonthlyBudget = false
}

/// What the monthly budget editor changes on one area: the budget for all
/// months and the value of one month.
struct MonthlyBudgetChange: Equatable {
    /// The budget for every month without a value of its own. Zero means no
    /// limit. Nil leaves what the area holds now, so a change made elsewhere
    /// in the meantime is not written back.
    var standard: Decimal?
    /// The value of the month. Nil lets the month follow the standard.
    var monthValue: Decimal?
    /// True leaves the value of the month as it is, whatever `monthValue` says.
    var keepsMonthValue = false

    /// A change of the month's value only, the standard stays as it is.
    static func month(_ amount: Decimal?, standard: Decimal? = nil) -> MonthlyBudgetChange {
        MonthlyBudgetChange(standard: standard, monthValue: amount)
    }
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
    static func personal(currency: AppCurrency = .regionDefault()) -> BudgetGroup {
        BudgetGroup(
            name: String(localized: "Persönlich"),
            iconName: "person.fill",
            iconColorHex: BrandColor.lightHex,
            sortOrder: 0,
            currencyRawValue: currency.rawValue
        )
    }

    /// "Persönlich" stays for good. Only a surplus second one, or the copy of
    /// a copy of someone else's area of that name, can go.
    @MainActor
    static func isPermanent(_ group: BudgetGroup, among all: [BudgetGroup]) -> Bool {
        group.isPersonal(among: all)
            && !BudgetGroup.personalAreas(in: all).contains { $0.id != group.id && !$0.isArchived }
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
    func saveMonthlyBudgets(_ changes: [(group: BudgetGroup, change: MonthlyBudgetChange)], month: Date) throws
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
        if !draft.keepsMonthlyBudget {
            value.standardMonthlyBudget = draft.standardMonthlyBudget
        }
        value.greenBudgetThreshold = draft.greenBudgetThreshold
        value.orangeBudgetThreshold = draft.orangeBudgetThreshold
        if let code = draft.currencyRawValue {
            value.currencyRawValue = code
        } else if existing == nil {
            value.currencyRawValue = AppCurrency.newAreaDefault(in: modelContext).rawValue
        }
        if existing == nil {
            value.sortOrder = 0
            modelContext.insert(value)
        }

        if !draft.keepsMonthlyBudget {
            if let amount = draft.monthlyOverride {
                if let allocation = value.monthlyAllocation(for: draft.monthStart) {
                    allocation.amount = amount
                    allocation.updatedAt = .now
                } else {
                    insertAllocation(month: draft.monthStart, amount: amount, group: value)
                }
            } else if let allocation = value.monthlyAllocation(for: draft.monthStart) {
                modelContext.delete(allocation)
            }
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

        try modelContext.saveOrRollback()
        return value
    }

    /// The date a new month value is stored with: noon UTC on the first,
    /// as shared areas store it. Midnight in one time zone is still the
    /// previous month in another, so the value would move with the clock.
    static func storedMonthStart(for month: Date, calendar: Calendar = .autoupdatingCurrent) -> Date {
        AllocationMonthKey.canonicalMonthStart(
            for: AllocationMonthKey.monthKey(for: month, calendar: calendar)
        ) ?? month
    }

    private func insertAllocation(month: Date, amount: Decimal, group: BudgetGroup) {
        modelContext.insert(BudgetGroupMonthlyAllocation(monthStart: month, amount: amount, group: group))
    }

    /// Sets the standard budget and the value of one month. A month value
    /// equal to the standard is not kept as a value of its own, so the month
    /// keeps following the standard when that changes later. Other months
    /// are never touched.
    func saveMonthlyBudgets(_ changes: [(group: BudgetGroup, change: MonthlyBudgetChange)], month: Date) throws {
        for (group, change) in changes {
            var changed = false
            if let newStandard = change.standard.map({ max(.zero, $0) }),
               group.standardMonthlyBudget != newStandard {
                group.standardMonthlyBudget = newStandard
                changed = true
            }
            let standard = group.standardMonthlyBudget
            if !change.keepsMonthValue {
                let allocation = group.monthlyAllocation(for: month)
                if let amount = change.monthValue.map({ max(.zero, $0) }), amount != standard {
                    if let allocation {
                        if allocation.amount != amount {
                            allocation.amount = amount
                            allocation.updatedAt = .now
                            changed = true
                        }
                    } else {
                        insertAllocation(month: month, amount: amount, group: group)
                        changed = true
                    }
                } else if let allocation {
                    modelContext.delete(allocation)
                    changed = true
                }
            }
            if changed { group.updatedAt = .now }
        }
        try modelContext.saveOrRollback()
    }

    func reorder(_ groups: [BudgetGroup]) throws {
        for (index, group) in groups.enumerated() {
            group.sortOrder = index
            group.updatedAt = .now
        }
        try modelContext.saveOrRollback()
    }

    func archive(_ group: BudgetGroup) throws {
        try keepPersonalArea(group)
        group.isArchived = true
        group.updatedAt = .now
        try modelContext.saveOrRollback()
    }

    func restore(_ group: BudgetGroup, sortOrder: Int) throws {
        group.isArchived = false
        group.sortOrder = sortOrder
        group.updatedAt = .now
        try modelContext.saveOrRollback()
    }

    func delete(_ group: BudgetGroup) throws {
        try keepPersonalArea(group)
        let allocations = group.monthlyAllocations ?? []
        let budgets = group.budgets ?? []
        let fixedCosts = group.fixedCosts ?? []
        let savingsGoals = group.savingsGoals ?? []
        let contributions = savingsGoals.flatMap { $0.contributions ?? [] }
        let transactions = group.transactions ?? []

        allocations.forEach(modelContext.delete)
        contributions.forEach(modelContext.delete)
        budgets.forEach(modelContext.delete)
        fixedCosts.forEach(modelContext.delete)
        savingsGoals.forEach(modelContext.delete)
        transactions.forEach(modelContext.delete)
        modelContext.delete(group)

        try modelContext.saveOrRollback()
    }

    private func keepPersonalArea(_ group: BudgetGroup) throws {
        let all = try modelContext.fetch(FetchDescriptor<BudgetGroup>())
        if BudgetGroup.isPermanent(group, among: all) {
            throw BudgetGroupRepositoryError.personalAreaStays
        }
    }

}
