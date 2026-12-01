import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    @Test func thePersonalAreaTurnsGreenOnceAndKeepsALaterChoice() throws {
        let container = try ModelContainer(
            for: Schema([
                UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
                Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
                SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self
            ]),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
        let context = container.mainContext
        let defaults = try #require(UserDefaults(suiteName: "personal-color-test"))
        defaults.removePersistentDomain(forName: "personal-color-test")

        // Nothing to do yet, so it is not marked as done.
        try BudgetGroupMigration.useBrandColorForPersonalArea(in: context, defaults: defaults)
        let personal = BudgetGroup(name: "Persönlich", iconColorHex: "#007AFF")
        let other = BudgetGroup(name: "Haushalt", iconColorHex: "#007AFF")
        context.insert(personal)
        context.insert(other)
        try BudgetGroupMigration.useBrandColorForPersonalArea(in: context, defaults: defaults)
        #expect(personal.iconColorHex == BrandColor.lightHex)
        #expect(other.iconColorHex == "#007AFF")

        personal.iconColorHex = "#007AFF"
        try BudgetGroupMigration.useBrandColorForPersonalArea(in: context, defaults: defaults)
        #expect(personal.iconColorHex == "#007AFF")
    }

    @Test func thePersonalAreaCannotBeArchivedOrDeleted() throws {
        let container = try ModelContainer(
            for: Schema([
                UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
                Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
                SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self
            ]),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
        let context = container.mainContext
        let personal = BudgetGroup(name: "Persönlich")
        let other = BudgetGroup(name: "Haushalt")
        context.insert(personal)
        context.insert(other)
        try context.save()
        let repository = SwiftDataBudgetGroupRepository(modelContext: context)

        #expect(throws: BudgetGroupRepositoryError.self) { try repository.delete(personal) }
        #expect(throws: BudgetGroupRepositoryError.self) { try repository.archive(personal) }
        try repository.delete(other)
        #expect(try context.fetch(FetchDescriptor<BudgetGroup>()).map(\.name) == ["Persönlich"])

        // A second copy, as iCloud once produced, can still be removed.
        let copy = BudgetGroup(name: "Persönlich")
        context.insert(copy)
        try context.save()
        try repository.delete(copy)
    }

    private func budgetContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema([
                UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
                Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
                SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self
            ]),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
    }

    private func areaDraft(override: Decimal?) -> BudgetGroupDraft {
        BudgetGroupDraft(
            name: "Haushalt", iconName: "house.fill", iconColorHex: "#007AFF",
            standardMonthlyBudget: 1_000, greenBudgetThreshold: 70, orangeBudgetThreshold: 100,
            monthStart: Calendar.current.dateInterval(of: .month, for: .now)!.start,
            monthlyOverride: override, roundUpTransactionsEnabled: false
        )
    }

    private var noActivation: RoundUpActivationContext {
        RoundUpActivationContext(transactions: [], savingsGoals: [], contributions: [])
    }

    @Test func budgetGroupRepositorySetsAndRemovesMonthlyOverride() throws {
        let container = try budgetContainer()
        let context = container.mainContext
        let repository = SwiftDataBudgetGroupRepository(modelContext: context)

        let group = try repository.save(areaDraft(override: 800), to: nil, roundUp: noActivation)
        #expect(group.monthlyBudget(for: .now) == 800)

        try repository.save(areaDraft(override: nil), to: group, roundUp: noActivation)
        #expect(group.monthlyBudget(for: .now) == 1_000)
        #expect(try context.fetch(FetchDescriptor<BudgetGroupMonthlyAllocation>()).isEmpty)
    }

    @Test func budgetGroupRepositoryDeleteRemovesEverythingInside() throws {
        let container = try budgetContainer()
        let context = container.mainContext
        let groups = SwiftDataBudgetGroupRepository(modelContext: context)
        let group = try groups.save(areaDraft(override: 800), to: nil, roundUp: noActivation)
        try SwiftDataBudgetRepository(modelContext: context).save(
            BudgetDraft(
                name: "Essen", iconName: "cart.fill", iconColorHex: "#FF9500",
                limit: 100, includesFixedCosts: true, group: group
            ),
            to: nil
        )
        context.insert(Transaction(title: "Einkauf", amount: 5, group: group))
        try context.save()

        try groups.delete(group)

        #expect(try context.fetch(FetchDescriptor<BudgetGroup>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<Budget>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<Transaction>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<BudgetGroupMonthlyAllocation>()).isEmpty)
    }

    @Test func budgetRepositoryRenumbersRemainingBudgets() throws {
        let container = try budgetContainer()
        let context = container.mainContext
        let repository = SwiftDataBudgetRepository(modelContext: context)
        let first = Budget(name: "A")
        let second = Budget(name: "B")
        second.sortOrder = 1
        context.insert(first)
        context.insert(second)
        try context.save()

        try repository.archive(first, remaining: [second])

        #expect(first.isArchived)
        #expect(second.sortOrder == 0)
    }
}
