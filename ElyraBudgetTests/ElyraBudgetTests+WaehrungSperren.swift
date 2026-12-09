import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

/// Währung je Bereich: Sperren beim Verschieben, Uhr und Einladungshinweis.
@MainActor
extension ElyraBudgetTests {
    private func lockContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema([
                UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
                Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
                SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self
            ]),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
    }

    private func bookingDraft(group: BudgetGroup?) -> TransactionDraft {
        TransactionDraft(
            title: "Einkauf", amount: 20, date: .now, note: "",
            type: .expense, budget: nil, group: group
        )
    }

    // MARK: - Verschieben

    @Test func somethingMovesOnlyBetweenAreasWithTheSameCurrency() {
        let euro = BudgetGroup(name: "A", currencyRawValue: "EUR")
        let otherEuro = BudgetGroup(name: "B", currencyRawValue: "EUR")
        let pound = BudgetGroup(name: "C", currencyRawValue: "GBP")
        #expect(BudgetGroup.canMove(from: euro, to: otherEuro))
        #expect(!BudgetGroup.canMove(from: euro, to: pound))
        #expect(BudgetGroup.canMove(from: euro, to: euro))
        #expect(BudgetGroup.canMove(from: nil, to: pound))
        #expect(BudgetGroup.canMove(from: pound, to: nil))
        #expect(throws: AreaMoveError.self) { try BudgetGroup.requireSameCurrency(from: euro, to: pound) }
    }

    @Test func aBookingDoesNotMoveToAnAreaWithAnotherCurrency() throws {
        let container = try lockContainer()
        let context = container.mainContext
        let repository = SwiftDataTransactionRepository(modelContext: context)
        let euro = BudgetGroup(name: "Haushalt", currencyRawValue: "EUR")
        let sameCurrency = BudgetGroup(name: "Zweitwohnung", currencyRawValue: "EUR")
        let pound = BudgetGroup(name: "Urlaub", currencyRawValue: "GBP")
        [euro, sameCurrency, pound].forEach(context.insert)
        let none = RoundUpContext(savingsGoals: [], contributions: [])
        try repository.create(bookingDraft(group: euro), roundUp: none)
        let booking = try #require(context.fetch(FetchDescriptor<Transaction>()).first)
        let id = booking.id

        #expect(throws: AreaMoveError.self) {
            try repository.update(booking, with: bookingDraft(group: pound), roundUp: none)
        }
        // Nothing changed: same booking, same area, nothing new made.
        let after = try context.fetch(FetchDescriptor<Transaction>())
        #expect(after.count == 1 && after[0].id == id && after[0].group === euro)

        try repository.update(booking, with: bookingDraft(group: sameCurrency), roundUp: none)
        #expect(try context.fetch(FetchDescriptor<Transaction>()).first?.group === sameCurrency)
    }

    @Test func aFixedCostAndASavingsGoalStayInTheirCurrency() throws {
        let container = try lockContainer()
        let context = container.mainContext
        let euro = BudgetGroup(name: "Haushalt", currencyRawValue: "EUR")
        let pound = BudgetGroup(name: "Urlaub", currencyRawValue: "GBP")
        context.insert(euro)
        context.insert(pound)
        let cost = FixedCost(title: "Miete", amount: 500, group: euro)
        let goal = SavingsGoal(name: "Reise", group: euro)
        context.insert(cost)
        context.insert(goal)
        try context.save()

        let costDraft = FixedCostDraft(
            title: "Miete", amount: 600, frequency: .monthly, schedule: .fixedDay, anchorDate: .now,
            automaticBooking: true, reminderEnabled: false, isPaused: false, pauseUntil: .now,
            note: "", budget: nil, group: pound
        )
        #expect(throws: AreaMoveError.self) {
            try SwiftDataFixedCostRepository(modelContext: context).save(costDraft, to: cost)
        }
        #expect(cost.group === euro && cost.amount == 500)

        let goalDraft = SavingsGoalDraft(
            name: "Neu", type: .goal, iconName: "star", iconColorHex: "#007AFF", targetAmount: 100,
            targetDate: nil, contributionAmount: 10, frequency: .monthly, schedule: .fixedDay,
            anchorDate: .now, automaticBooking: false, note: "", budget: nil, fixedCost: nil, group: pound
        )
        #expect(throws: AreaMoveError.self) {
            try SwiftDataSavingsRepository(modelContext: context).save(goalDraft, to: goal)
        }
        #expect(goal.group === euro && goal.name == "Reise")
    }

    @Test func newItemsMayChooseAnyAreaAndTheAreaKeepsItsCurrencyOnceItHasContent() throws {
        let container = try lockContainer()
        let context = container.mainContext
        let pound = BudgetGroup(name: "Urlaub", currencyRawValue: "GBP")
        context.insert(pound)
        let draft = FixedCostDraft(
            title: "Hotel", amount: 80, frequency: .monthly, schedule: .fixedDay, anchorDate: .now,
            automaticBooking: false, reminderEnabled: false, isPaused: false, pauseUntil: .now,
            note: "", budget: nil, group: pound
        )
        _ = try SwiftDataFixedCostRepository(modelContext: context).save(draft, to: nil)
        #expect(pound.hasCurrencyContent)
    }

    // MARK: - Uhr

    @Test func theWatchShowsTheCurrencyOfTheChosenArea() throws {
        let container = try lockContainer()
        let context = container.mainContext
        context.insert(UserSettings(currencyRawValue: "USD"))
        let euro = BudgetGroup(name: "Haushalt", currencyRawValue: "EUR")
        let pound = BudgetGroup(name: "Urlaub", currencyRawValue: "GBP")
        euro.createdAt = Date(timeIntervalSince1970: 1_700_000_000)
        pound.createdAt = Date(timeIntervalSince1970: 1_700_100_000)
        context.insert(euro)
        context.insert(pound)
        context.insert(Budget(name: "Hotel", limit: 500, group: pound))
        try context.save()

        let onPhone = try WatchSyncService.makeSnapshot(
            context: context, hasPro: true, persistedAreaID: pound.id.uuidString
        )
        // Not the person's own USD.
        #expect(onPhone.currencyCode == "GBP")
        #expect(onPhone.areas.first { $0.id == euro.id }?.currencyCode == "EUR")
        #expect(onPhone.areas.first { $0.id == pound.id }?.currencyCode == "GBP")

        // The watch chooses another area: its currency comes with it, also for the complication.
        let onWatch = onPhone.showing(areaID: euro.id)
        #expect(onWatch.currencyCode == "EUR")
        #expect(WatchComplicationContent(snapshot: onWatch).currencyCode == "EUR")

        // A phone from before areas had one sends none: the snapshot's applies.
        var older = onPhone
        older.areas = older.areas.map { var area = $0; area.currencyCode = nil; return area }
        #expect(older.showing(areaID: euro.id).currencyCode == "GBP")
        #expect(try WatchSnapshot.decode(from: try older.jsonData()).areas.allSatisfy { $0.currencyCode == nil })
        // And the currency survives the way to the watch.
        #expect(try WatchSnapshot.decode(from: try onPhone.jsonData()).areas.map(\.currencyCode).sorted { ($0 ?? "") < ($1 ?? "") } == ["EUR", "GBP"])
        #expect(try WatchSnapshot.decode(from: try onPhone.jsonData()).showing(areaID: euro.id).currencyCode == "EUR")
    }

    @Test func aSnapshotWithoutProCarriesTheOwnCurrencyOnly() throws {
        let container = try lockContainer()
        let context = container.mainContext
        context.insert(UserSettings(currencyRawValue: "CHF"))
        context.insert(BudgetGroup(name: "Urlaub", currencyRawValue: "GBP"))
        let locked = try WatchSyncService.makeSnapshot(context: context, hasPro: false, persistedAreaID: "")
        #expect(locked.currencyCode == "CHF" && locked.areas.isEmpty)
    }

    // MARK: - Einladung

    @Test func theInvitationPreviewReadsNameAndCurrency() throws {
        let json = #"[{"name":"Urlaub","currency":"GBP"}]"#
        let preview = try #require(InvitationPreview.first(in: Data(json.utf8)))
        #expect(preview == InvitationPreview(name: "Urlaub", currency: "GBP"))
        #expect(preview.currencyTitle.contains("£"))
        // No valid code, or a server without the function: nothing to show.
        #expect(InvitationPreview.first(in: Data("[]".utf8)) == nil)
        #expect(InvitationPreview.first(in: Data(#"{"message":"x"}"#.utf8)) == nil)
        // A currency this version does not know is shown as its code.
        #expect(InvitationPreview(name: "X", currency: "JPY").currencyTitle == "JPY")
    }
}
