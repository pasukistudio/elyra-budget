import Foundation
import SwiftData

enum BudgetGroupMigration {
    /// Set once the areas of an earlier version have taken the currency their
    /// owner had chosen for the whole app.
    static let areaCurrencyKey = "elyraBudget.areaCurrency.migrated.v1"

    /// Before areas had a currency, the person's own setting applied to all of
    /// them. From the first start with this version on, every existing area
    /// keeps showing exactly that currency, so nothing changes visibly. Runs
    /// once. A store without a profile is a new installation, whose areas are
    /// created with the right currency, so there is nothing to carry over.
    /// Returns whether areas were changed.
    @discardableResult
    static func assignOwnCurrencyToAreas(
        in modelContext: ModelContext,
        defaults: UserDefaults = .standard
    ) throws -> Bool {
        guard !defaults.bool(forKey: areaCurrencyKey) else { return false }
        let profile = try modelContext.fetch(FetchDescriptor<UserSettings>()).first
        guard let profile else {
            defaults.set(true, forKey: areaCurrencyKey)
            return false
        }

        var didChange = false
        for group in try modelContext.fetch(FetchDescriptor<BudgetGroup>())
        where group.currencyRawValue != profile.currencyRawValue {
            group.currencyRawValue = profile.currencyRawValue
            didChange = true
        }
        if didChange {
            do {
                try modelContext.save()
            } catch {
                // The flag stays unset, so the next start tries again.
                modelContext.rollback()
                throw error
            }
        }
        defaults.set(true, forKey: areaCurrencyKey)
        return didChange
    }

    static func migrateBudgetStatusThresholds(
        in modelContext: ModelContext
    ) throws {
        let groups = try modelContext.fetch(FetchDescriptor<BudgetGroup>())
        guard !groups.isEmpty,
              let profile = try modelContext.fetch(FetchDescriptor<UserSettings>()).first,
              profile.greenBudgetThreshold != 70 || profile.orangeBudgetThreshold != 100
        else {
            return
        }

        var didChange = false
        for group in groups where group.greenBudgetThreshold == 70 && group.orangeBudgetThreshold == 100 {
            group.greenBudgetThreshold = profile.greenBudgetThreshold
            group.orangeBudgetThreshold = max(
                profile.orangeBudgetThreshold,
                profile.greenBudgetThreshold + 1
            )
            group.updatedAt = .now
            didChange = true
        }

        if didChange {
            do {
                try modelContext.save()
            } catch {
                modelContext.rollback()
                throw error
            }
        }
    }

    static func ensureAtLeastOneActiveGroup(
        in modelContext: ModelContext
    ) throws {
        let groups = try modelContext.fetch(FetchDescriptor<BudgetGroup>())
        guard !groups.isEmpty, groups.allSatisfy(\.isArchived),
              let group = groups.first else {
            return
        }

        group.isArchived = false
        group.updatedAt = .now
        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            throw error
        }
    }

    static let personalColorKey = "elyraBudget.personalAreaColorMigrated"

    /// "Persönlich" used to start blue. Done once, so choosing blue again
    /// afterwards stays.
    static func useBrandColorForPersonalArea(
        in modelContext: ModelContext,
        defaults: UserDefaults = .standard
    ) throws {
        guard !defaults.bool(forKey: personalColorKey) else { return }
        let personal = BudgetGroup.personalAreas(in: try modelContext.fetch(FetchDescriptor<BudgetGroup>()))
        // Without the area, for example before an import, try again later.
        guard !personal.isEmpty else { return }
        for group in personal where group.iconColorHex.caseInsensitiveCompare(ColorPreset.blue.hex) == .orderedSame {
            group.iconColorHex = BrandColor.lightHex
            group.updatedAt = .now
        }
        try modelContext.save()
        defaults.set(true, forKey: personalColorKey)
    }

    @discardableResult
    static func ensureDefaultGroupAndMigrate(
        in modelContext: ModelContext
    ) throws -> BudgetGroup {
        let groups = try modelContext.fetch(FetchDescriptor<BudgetGroup>())
        let activeGroups = groups.filter { !$0.isArchived }
        let personal = BudgetGroup.personalAreas(in: groups)
        let group = activeGroups.first { g in personal.contains { $0 === g } }
            ?? activeGroups.first
            ?? personal.first
            ?? groups.first
            ?? BudgetGroup.personal(currency: .newAreaDefault(in: modelContext))

        var didChange = false
        if group.isArchived {
            group.isArchived = false
            group.updatedAt = .now
            didChange = true
        }

        if groups.isEmpty {
            modelContext.insert(group)
            didChange = true
        }

        let budgets = try modelContext.fetch(FetchDescriptor<Budget>())
        let fixedCosts = try modelContext.fetch(FetchDescriptor<FixedCost>())
        let savingsGoals = try modelContext.fetch(FetchDescriptor<SavingsGoal>())
        let transactions = try modelContext.fetch(FetchDescriptor<Transaction>())

        for budget in budgets where budget.group == nil {
            budget.group = group
            didChange = true
        }
        for fixedCost in fixedCosts where fixedCost.group == nil {
            fixedCost.group = fixedCost.budget?.group ?? group
            didChange = true
        }
        for savingsGoal in savingsGoals where savingsGoal.group == nil {
            savingsGoal.group = savingsGoal.budget?.group ?? group
            didChange = true
        }
        for transaction in transactions where transaction.group == nil {
            transaction.group = transaction.budget?.group ?? group
            didChange = true
        }

        if didChange {
            do {
                try modelContext.save()
            } catch {
                modelContext.rollback()
                throw error
            }
        }

        return group
    }
}
