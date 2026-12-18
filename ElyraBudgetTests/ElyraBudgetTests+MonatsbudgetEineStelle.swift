import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

/// Das Monatsbudget wird nur an einer Stelle bearbeitet. Diese Tests halten
/// fest, was das Speichern von Standardbetrag und Monatswert tut.
@MainActor
extension ElyraBudgetTests {
    private func monatsbudgetContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema([
                UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
                Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
                SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self
            ]),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
    }

    private func monatsbudgetTag(_ month: Int, year: Int = 2026) -> Date {
        Calendar.current.date(from: DateComponents(year: year, month: month, day: 10, hour: 12))!
    }

    private func monatsbudgetBereich(
        _ context: ModelContext,
        name: String = "Haushalt",
        standard: Decimal = 1_000,
        currency: String = "EUR"
    ) -> BudgetGroup {
        let group = BudgetGroup(name: name, standardMonthlyBudget: standard, currencyRawValue: currency)
        context.insert(group)
        return group
    }

    private func monatsbudgetEntwurf(
        for group: BudgetGroup,
        standard: Decimal,
        override: Decimal?,
        month: Date
    ) -> BudgetGroupDraft {
        BudgetGroupDraft(
            name: group.name, iconName: group.iconName, iconColorHex: group.iconColorHex,
            standardMonthlyBudget: standard, greenBudgetThreshold: group.greenBudgetThreshold,
            orangeBudgetThreshold: group.orangeBudgetThreshold,
            monthStart: Calendar.current.dateInterval(of: .month, for: month)!.start,
            monthlyOverride: override, roundUpTransactionsEnabled: group.roundUpTransactionsEnabled
        )
    }

    // MARK: - Heutiges Verhalten (Bereichs-Editor und Übersicht)

    @Test func areaEditorSavesStandardAndMonthValueSeparately() throws {
        let context = try monatsbudgetContainer().mainContext
        let group = monatsbudgetBereich(context)
        let repository = SwiftDataBudgetGroupRepository(modelContext: context)
        let december = monatsbudgetTag(12)

        try repository.save(
            monatsbudgetEntwurf(for: group, standard: 1_200, override: 800, month: december),
            to: group, roundUp: RoundUpActivationContext(savingsGoals: [])
        )
        #expect(group.standardMonthlyBudget == 1_200)
        #expect(group.monthlyBudget(for: december) == 800)
        // Another month follows the standard.
        #expect(group.monthlyBudget(for: monatsbudgetTag(11)) == 1_200)
        #expect(group.monthlyBudget(for: monatsbudgetTag(1, year: 2027)) == 1_200)

        // No value of its own: the month takes the standard again.
        try repository.save(
            monatsbudgetEntwurf(for: group, standard: 1_200, override: nil, month: december),
            to: group, roundUp: RoundUpActivationContext(savingsGoals: [])
        )
        #expect(group.monthlyAllocation(for: december) == nil)
        #expect(group.monthlyBudget(for: december) == 1_200)
    }

    @Test func monthValuesOfOtherMonthsStayWhenOneMonthChanges() throws {
        let context = try monatsbudgetContainer().mainContext
        let group = monatsbudgetBereich(context)
        let repository = SwiftDataBudgetGroupRepository(modelContext: context)

        try repository.setMonthlyBudgets([(group: group, amount: 700)], month: monatsbudgetTag(10))
        try repository.setMonthlyBudgets([(group: group, amount: 900)], month: monatsbudgetTag(11))
        try repository.setMonthlyBudgets([(group: group, amount: 1_500)], month: monatsbudgetTag(12))
        try repository.setMonthlyBudgets([(group: group, amount: 1_000)], month: monatsbudgetTag(12))

        #expect(group.monthlyBudget(for: monatsbudgetTag(10)) == 700)
        #expect(group.monthlyBudget(for: monatsbudgetTag(11)) == 900)
        #expect(group.monthlyAllocation(for: monatsbudgetTag(12)) == nil)
        #expect((group.monthlyAllocations ?? []).count == 2)
    }

    @Test func monthValueEqualToTheStandardIsNotKeptAndZeroIs() throws {
        let context = try monatsbudgetContainer().mainContext
        let group = monatsbudgetBereich(context)
        let repository = SwiftDataBudgetGroupRepository(modelContext: context)
        let december = monatsbudgetTag(12)

        try repository.setMonthlyBudgets([(group: group, amount: 1_000)], month: december)
        #expect(group.monthlyAllocation(for: december) == nil)

        // An emptied field counts as zero: the month has no budget.
        try repository.setMonthlyBudgets([(group: group, amount: 0)], month: december)
        #expect(group.monthlyAllocation(for: december)?.amount == 0)
        #expect(group.monthlyBudget(for: december) == 0)

        // An area without a standard stays without a value for a zero.
        let free = monatsbudgetBereich(context, name: "Frei", standard: 0)
        try repository.setMonthlyBudgets([(group: free, amount: 0)], month: december)
        #expect(free.monthlyAllocation(for: december) == nil)
    }

    @Test func monthValuesOfSeveralAreasAndCurrenciesStaySeparate() throws {
        let context = try monatsbudgetContainer().mainContext
        let home = monatsbudgetBereich(context, name: "Haushalt", standard: 1_000, currency: "EUR")
        let trip = monatsbudgetBereich(context, name: "Reise", standard: 500, currency: "GBP")
        let repository = SwiftDataBudgetGroupRepository(modelContext: context)
        let december = monatsbudgetTag(12)

        try repository.setMonthlyBudgets(
            [(group: home, amount: 1_100), (group: trip, amount: 300)],
            month: december
        )
        #expect(home.monthlyBudget(for: december) == 1_100)
        #expect(trip.monthlyBudget(for: december) == 300)
        #expect(home.standardMonthlyBudget == 1_000)
        #expect(trip.standardMonthlyBudget == 500)
        // The amount is never converted and the currency stays.
        #expect(home.currencyRawValue == "EUR")
        #expect(trip.currencyRawValue == "GBP")
    }

    @Test func archivedAreaKeepsItsValuesAndStaysArchived() throws {
        let context = try monatsbudgetContainer().mainContext
        let group = monatsbudgetBereich(context)
        let repository = SwiftDataBudgetGroupRepository(modelContext: context)
        let december = monatsbudgetTag(12)
        try repository.setMonthlyBudgets([(group: group, amount: 400)], month: december)
        try repository.archive(group)

        // Restoring brings the values back as they were.
        try repository.restore(group, sortOrder: 0)
        #expect(group.standardMonthlyBudget == 1_000)
        #expect(group.monthlyBudget(for: december) == 400)

        try repository.archive(group)
        try repository.setMonthlyBudgets([(group: group, amount: 450)], month: december)
        #expect(group.isArchived)
        #expect(group.monthlyBudget(for: december) == 450)
    }
}
