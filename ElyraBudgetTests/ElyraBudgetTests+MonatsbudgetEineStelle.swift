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

    /// Sets the month value only; the standard budget stays as it is.
    private func monatsbudgetMonat(
        _ repository: SwiftDataBudgetGroupRepository,
        _ group: BudgetGroup,
        _ amount: Decimal?,
        _ month: Date
    ) throws {
        try repository.saveMonthlyBudgets(
            [(group: group, change: .month(amount, standard: group.standardMonthlyBudget))],
            month: month
        )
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
        let container = try monatsbudgetContainer()
        let context = container.mainContext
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
        let container = try monatsbudgetContainer()
        let context = container.mainContext
        let group = monatsbudgetBereich(context)
        let repository = SwiftDataBudgetGroupRepository(modelContext: context)

        try monatsbudgetMonat(repository, group, 700, monatsbudgetTag(10))
        try monatsbudgetMonat(repository, group, 900, monatsbudgetTag(11))
        try monatsbudgetMonat(repository, group, 1_500, monatsbudgetTag(12))
        try monatsbudgetMonat(repository, group, 1_000, monatsbudgetTag(12))

        #expect(group.monthlyBudget(for: monatsbudgetTag(10)) == 700)
        #expect(group.monthlyBudget(for: monatsbudgetTag(11)) == 900)
        #expect(group.monthlyAllocation(for: monatsbudgetTag(12)) == nil)
        #expect((group.monthlyAllocations ?? []).count == 2)
    }

    @Test func monthValueEqualToTheStandardIsNotKeptAndZeroIs() throws {
        let container = try monatsbudgetContainer()
        let context = container.mainContext
        let group = monatsbudgetBereich(context)
        let repository = SwiftDataBudgetGroupRepository(modelContext: context)
        let december = monatsbudgetTag(12)

        try monatsbudgetMonat(repository, group, 1_000, december)
        #expect(group.monthlyAllocation(for: december) == nil)

        // An emptied field counts as zero: the month has no budget.
        try monatsbudgetMonat(repository, group, 0, december)
        #expect(group.monthlyAllocation(for: december)?.amount == 0)
        #expect(group.monthlyBudget(for: december) == 0)

        // An area without a standard stays without a value for a zero.
        let free = monatsbudgetBereich(context, name: "Frei", standard: 0)
        try monatsbudgetMonat(repository, free, 0, december)
        #expect(free.monthlyAllocation(for: december) == nil)
    }

    @Test func monthValuesOfSeveralAreasAndCurrenciesStaySeparate() throws {
        let container = try monatsbudgetContainer()
        let context = container.mainContext
        let home = monatsbudgetBereich(context, name: "Haushalt", standard: 1_000, currency: "EUR")
        let trip = monatsbudgetBereich(context, name: "Reise", standard: 500, currency: "GBP")
        let repository = SwiftDataBudgetGroupRepository(modelContext: context)
        let december = monatsbudgetTag(12)

        try repository.saveMonthlyBudgets(
            [
                (group: home, change: .month(1_100, standard: 1_000)),
                (group: trip, change: .month(300, standard: 500))
            ],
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
        let container = try monatsbudgetContainer()
        let context = container.mainContext
        let group = monatsbudgetBereich(context)
        let repository = SwiftDataBudgetGroupRepository(modelContext: context)
        let december = monatsbudgetTag(12)
        try monatsbudgetMonat(repository, group, 400, december)
        try repository.archive(group)

        // Restoring brings the values back as they were.
        try repository.restore(group, sortOrder: 0)
        #expect(group.standardMonthlyBudget == 1_000)
        #expect(group.monthlyBudget(for: december) == 400)

        try repository.archive(group)
        try monatsbudgetMonat(repository, group, 450, december)
        #expect(group.isArchived)
        #expect(group.monthlyBudget(for: december) == 450)
    }

    // MARK: - Ein Editor für Standard und Monatswert

    @Test func oneEditorSavesStandardAndMonthValueTogether() throws {
        let container = try monatsbudgetContainer()
        let context = container.mainContext
        let group = monatsbudgetBereich(context)
        let repository = SwiftDataBudgetGroupRepository(modelContext: context)
        let december = monatsbudgetTag(12)
        try monatsbudgetMonat(repository, group, 700, monatsbudgetTag(11))

        var draft = MonthlyBudgetDraft(group: group, month: december)
        #expect(draft.standard == 1_000)
        #expect(draft.monthValue == nil)
        draft.standard = 1_300
        draft.monthValue = 900
        try repository.saveMonthlyBudgets([(group: group, change: draft.change)], month: december)

        #expect(group.standardMonthlyBudget == 1_300)
        #expect(group.monthlyBudget(for: december) == 900)
        // November keeps its own value, January follows the new standard.
        #expect(group.monthlyBudget(for: monatsbudgetTag(11)) == 700)
        #expect(group.monthlyBudget(for: monatsbudgetTag(1, year: 2027)) == 1_300)
    }

    @Test func emptyingTheMonthFieldLetsTheMonthFollowTheStandard() throws {
        let container = try monatsbudgetContainer()
        let context = container.mainContext
        let group = monatsbudgetBereich(context)
        let repository = SwiftDataBudgetGroupRepository(modelContext: context)
        let december = monatsbudgetTag(12)
        try monatsbudgetMonat(repository, group, 400, december)

        var draft = MonthlyBudgetDraft(group: group, month: december)
        #expect(draft.monthValue == 400)
        draft.monthValue = nil
        try repository.saveMonthlyBudgets([(group: group, change: draft.change)], month: december)
        #expect(group.monthlyAllocation(for: december) == nil)
        #expect(group.monthlyBudget(for: december) == 1_000)
    }

    @Test func aTypedZeroForTheMonthIsAValueAndAnEmptyFieldIsNot() throws {
        let container = try monatsbudgetContainer()
        let context = container.mainContext
        let group = monatsbudgetBereich(context)
        let repository = SwiftDataBudgetGroupRepository(modelContext: context)
        let december = monatsbudgetTag(12)

        var draft = MonthlyBudgetDraft(group: group, month: december)
        let untouched = EditorValues(draft.editorFields)
        draft.monthValue = 0
        #expect(EditorValues(draft.editorFields) != untouched)
        try repository.saveMonthlyBudgets([(group: group, change: draft.change)], month: december)
        #expect(group.monthlyAllocation(for: december)?.amount == 0)
    }

    @Test func emptyingTheStandardRemovesTheLimitButKeepsMonthValues() throws {
        let container = try monatsbudgetContainer()
        let context = container.mainContext
        let group = monatsbudgetBereich(context)
        let repository = SwiftDataBudgetGroupRepository(modelContext: context)
        let december = monatsbudgetTag(12)
        try monatsbudgetMonat(repository, group, 400, december)

        var draft = MonthlyBudgetDraft(group: group, month: december)
        draft.standard = nil
        try repository.saveMonthlyBudgets([(group: group, change: draft.change)], month: december)
        #expect(group.standardMonthlyBudget == 0)
        #expect(group.monthlyBudget(for: december) == 400)
        #expect(group.monthlyBudget(for: monatsbudgetTag(11)) == 0)
    }

    @Test func aMonthValueThatWasNotTouchedStaysEvenIfItEqualsTheStandard() throws {
        let container = try monatsbudgetContainer()
        let context = container.mainContext
        let group = monatsbudgetBereich(context)
        let december = monatsbudgetTag(12)
        // As the area editor once saved it: equal to the standard, but set on purpose.
        context.insert(BudgetGroupMonthlyAllocation(
            monthStart: Calendar.current.dateInterval(of: .month, for: december)!.start,
            amount: 1_000, group: group
        ))
        let repository = SwiftDataBudgetGroupRepository(modelContext: context)

        var draft = MonthlyBudgetDraft(group: group, month: december)
        draft.standard = 1_500
        try repository.saveMonthlyBudgets([(group: group, change: draft.change)], month: december)
        #expect(group.monthlyBudget(for: december) == 1_000)
        #expect(group.standardMonthlyBudget == 1_500)

        // Saving without a change does nothing.
        let stamp = group.updatedAt
        let again = MonthlyBudgetDraft(group: group, month: december)
        try repository.saveMonthlyBudgets([(group: group, change: again.change)], month: december)
        #expect(group.updatedAt == stamp)
    }

    @Test func areaEditorKeepsWhatTheMonthlyBudgetEditorSaved() throws {
        let container = try monatsbudgetContainer()
        let context = container.mainContext
        let group = monatsbudgetBereich(context)
        let repository = SwiftDataBudgetGroupRepository(modelContext: context)
        let december = monatsbudgetTag(12)
        try monatsbudgetMonat(repository, group, 600, december)
        group.standardMonthlyBudget = 1_400

        // The area editor opened before and still holds the old amounts.
        var draft = monatsbudgetEntwurf(for: group, standard: 1_000, override: nil, month: december)
        draft.name = "Wohnung"
        draft.keepsMonthlyBudget = true
        try repository.save(draft, to: group, roundUp: RoundUpActivationContext(savingsGoals: []))

        #expect(group.name == "Wohnung")
        #expect(group.standardMonthlyBudget == 1_400)
        #expect(group.monthlyBudget(for: december) == 600)
    }

    @Test func aNewAreaTakesItsStandardBudgetFromTheAreaEditor() throws {
        let container = try monatsbudgetContainer()
        let context = container.mainContext
        let repository = SwiftDataBudgetGroupRepository(modelContext: context)
        let draft = BudgetGroupDraft(
            name: "Neu", iconName: "house.fill", iconColorHex: "#007AFF",
            standardMonthlyBudget: 750, greenBudgetThreshold: 70, orangeBudgetThreshold: 100,
            monthStart: monatsbudgetTag(12), monthlyOverride: nil, roundUpTransactionsEnabled: false,
            currencyRawValue: "CHF"
        )
        let area = try repository.save(draft, to: nil, roundUp: RoundUpActivationContext(savingsGoals: []))
        #expect(area.standardMonthlyBudget == 750)
        #expect(area.currencyRawValue == "CHF")
        #expect((area.monthlyAllocations ?? []).isEmpty)
    }

    @Test func severalAreasSaveTheirOwnAmountsInTheirOwnCurrency() throws {
        let container = try monatsbudgetContainer()
        let context = container.mainContext
        let home = monatsbudgetBereich(context, name: "Haushalt", standard: 1_000, currency: "EUR")
        let trip = monatsbudgetBereich(context, name: "Reise", standard: 500, currency: "GBP")
        let repository = SwiftDataBudgetGroupRepository(modelContext: context)
        let december = monatsbudgetTag(12)

        var homeDraft = MonthlyBudgetDraft(group: home, month: december)
        var tripDraft = MonthlyBudgetDraft(group: trip, month: december)
        homeDraft.standard = 1_100
        tripDraft.monthValue = 250
        try repository.saveMonthlyBudgets(
            [(group: home, change: homeDraft.change), (group: trip, change: tripDraft.change)],
            month: december
        )
        #expect(home.standardMonthlyBudget == 1_100)
        #expect(home.monthlyAllocation(for: december) == nil)
        #expect(trip.standardMonthlyBudget == 500)
        #expect(trip.monthlyBudget(for: december) == 250)
        #expect(home.currencyRawValue == "EUR")
        #expect(trip.currencyRawValue == "GBP")
    }

    @Test func aStandardChangedElsewhereIsNotWrittenBackByTheEditor() throws {
        let container = try monatsbudgetContainer()
        let context = container.mainContext
        let group = monatsbudgetBereich(context)
        let repository = SwiftDataBudgetGroupRepository(modelContext: context)
        let december = monatsbudgetTag(12)

        // The editor opens, then another member or device changes the standard.
        var draft = MonthlyBudgetDraft(group: group, month: december)
        group.standardMonthlyBudget = 1_800
        draft.monthValue = 700
        try repository.saveMonthlyBudgets([(group: group, change: draft.change)], month: december)

        #expect(group.standardMonthlyBudget == 1_800)
        #expect(group.monthlyBudget(for: december) == 700)

        // A standard the person did change is saved.
        var edited = MonthlyBudgetDraft(group: group, month: december)
        edited.standard = 2_000
        try repository.saveMonthlyBudgets([(group: group, change: edited.change)], month: december)
        #expect(group.standardMonthlyBudget == 2_000)
    }
}
