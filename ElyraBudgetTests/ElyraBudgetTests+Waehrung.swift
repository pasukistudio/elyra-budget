import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

/// Währung je Bereich: Tabelle, Anzeige, Migration, Auswahl und Abgleich.
@MainActor
extension ElyraBudgetTests {
    private func currencyContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema([
                UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
                Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
                SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self
            ]),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
    }

    private func spaced(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{00A0}", with: " ").replacingOccurrences(of: "\u{202F}", with: " ")
    }

    // MARK: - Tabelle

    @Test func theCurrencyTableHasTheTwelveCodesInPickerOrder() {
        #expect(AppCurrency.allCases.map(\.rawValue) == [
            "EUR", "USD", "GBP", "CHF", "CAD", "AUD", "NZD", "SEK", "NOK", "DKK", "PLN", "CZK"
        ])
        #expect(AppCurrency.allCases.allSatisfy { $0.fractionDigits == 2 })
        #expect(Set(AppCurrency.allCases.map(\.symbol)).isSuperset(of: ["€", "$", "£", "CHF", "zł", "Kč"]))
        #expect(AppCurrency.resolved("XYZ") == .eur)
        #expect(AppCurrency(rawValue: "JPY") == nil)
    }

    @Test func theRegionDecidesTheDefaultCurrencyOfANewInstallation() {
        #expect(AppCurrency.regionDefault(for: Locale(identifier: "en_GB")) == .gbp)
        #expect(AppCurrency.regionDefault(for: Locale(identifier: "de_CH")) == .chf)
        #expect(AppCurrency.regionDefault(for: Locale(identifier: "en_AU")) == .aud)
        #expect(AppCurrency.regionDefault(for: Locale(identifier: "pl_PL")) == .pln)
        // Not in the list, or no region: the euro.
        #expect(AppCurrency.regionDefault(for: Locale(identifier: "ja_JP")) == .eur)
        #expect(AppCurrency.regionDefault(for: Locale(identifier: "de_DE")) == .eur)
        #expect(AppCurrency.regionDefault(for: Locale(identifier: "en")) == .eur)
    }

    @Test func amountsTakeSymbolAndPlaceFromTheLanguage() {
        let german = Locale(identifier: "de_DE")
        let english = Locale(identifier: "en_US")
        let amount = Decimal(string: "1234.5")!
        func text(_ code: String, _ locale: Locale) -> String {
            spaced(amount.formatted(.currency(code: code).locale(locale)))
        }
        // The symbol follows the euro in German and leads in English.
        #expect(text("EUR", german) == "1.234,50 €")
        #expect(text("EUR", english) == "€1,234.50")
        #expect(text("GBP", english) == "£1,234.50")
        #expect(text("GBP", german) == "1.234,50 £")
        // Codes without a short symbol in the language stay readable.
        #expect(text("CHF", german) == "1.234,50 CHF")
        #expect(text("SEK", german).hasSuffix("SEK") || text("SEK", german).hasSuffix("kr"))
        #expect(text("PLN", german).hasPrefix("1.234,50"))
        for currency in AppCurrency.allCases {
            #expect(text(currency.rawValue, english).contains("1,234.50"))
        }
    }

    // MARK: - Auswahl und Schalter

    @Test func theChoiceOfAForeignCurrencyWaitsForTheSwitch() {
        // Closed: the euro, the person's own currency, and what the area has.
        #expect(CurrencyFeature.choicesForArea(current: .eur, own: .eur, open: false) == [.eur])
        #expect(CurrencyFeature.choicesForArea(current: .eur, own: .gbp, open: false) == [.eur, .gbp])
        #expect(CurrencyFeature.choicesForArea(current: .cad, own: .eur, open: false) == [.eur, .cad])
        #expect(CurrencyFeature.choicesForArea(current: .eur, own: .eur, open: true) == AppCurrency.allCases)
        #expect(CurrencyFeature.choicesForOwn(current: .eur, open: false) == [.eur, .usd, .gbp, .chf])
        #expect(CurrencyFeature.choicesForOwn(current: .aud, open: false) == [.eur, .usd, .gbp, .chf, .aud])
        #expect(CurrencyFeature.choicesForOwn(current: .eur, open: true) == AppCurrency.allCases)
        // Shipped closed.
        #expect(CurrencyFeature.foreignCurrenciesOpen == false)
    }

    // MARK: - Migration

    @Test func existingAreasKeepTheCurrencyThePersonHadChosen() throws {
        let container = try currencyContainer()
        let context = container.mainContext
        defer { withExtendedLifetime(container) {} }
        let defaults = try #require(UserDefaults(suiteName: "area-currency-test-1"))
        defaults.removePersistentDomain(forName: "area-currency-test-1")
        context.insert(UserSettings(currencyRawValue: "USD"))
        let home = BudgetGroup(name: "Haushalt")
        let travel = BudgetGroup(name: "Reise")
        context.insert(home)
        context.insert(travel)
        // What SwiftData fills in for a store from before: the default.
        #expect(home.currencyRawValue == "EUR")

        #expect(try BudgetGroupMigration.assignOwnCurrencyToAreas(in: context, defaults: defaults))
        #expect(home.currencyRawValue == "USD")
        #expect(travel.currency == .usd)

        // Once only: a later choice of the area stays.
        home.currencyRawValue = "GBP"
        #expect(try !BudgetGroupMigration.assignOwnCurrencyToAreas(in: context, defaults: defaults))
        #expect(home.currencyRawValue == "GBP")
    }

    @Test func aNewInstallationHasNothingToCarryOver() throws {
        let container = try currencyContainer()
        let context = container.mainContext
        defer { withExtendedLifetime(container) {} }
        let defaults = try #require(UserDefaults(suiteName: "area-currency-test-2"))
        defaults.removePersistentDomain(forName: "area-currency-test-2")
        let area = BudgetGroup.personal(currency: .gbp)
        context.insert(area)
        // No profile yet: the area was made with the right currency.
        #expect(try !BudgetGroupMigration.assignOwnCurrencyToAreas(in: context, defaults: defaults))
        // A profile made afterwards, with another choice, does not rewrite it.
        context.insert(UserSettings(currencyRawValue: "USD"))
        #expect(try !BudgetGroupMigration.assignOwnCurrencyToAreas(in: context, defaults: defaults))
        #expect(area.currencyRawValue == "GBP")
    }

    @Test func anAreaWithoutAProfileTakesTheRegionAndLaterOnesTheOwnCurrency() throws {
        let container = try currencyContainer()
        let context = container.mainContext
        defer { withExtendedLifetime(container) {} }
        #expect(AppCurrency.newAreaDefault(in: context) == AppCurrency.regionDefault())
        context.insert(UserSettings(currencyRawValue: "CHF"))
        #expect(AppCurrency.newAreaDefault(in: context) == .chf)

        let repository = SwiftDataBudgetGroupRepository(modelContext: context)
        let draft = BudgetGroupDraft(
            name: "Neu", iconName: "house.fill", iconColorHex: "#007AFF", standardMonthlyBudget: 0,
            greenBudgetThreshold: 70, orangeBudgetThreshold: 100, monthStart: .now,
            monthlyOverride: nil, roundUpTransactionsEnabled: false
        )
        let created = try repository.save(draft, to: nil, roundUp: RoundUpActivationContext(savingsGoals: []))
        #expect(created.currencyRawValue == "CHF")
        // Saving without a currency leaves the area's own; with one, sets it.
        var other = draft
        other.currencyRawValue = "GBP"
        let saved = try repository.save(other, to: created, roundUp: RoundUpActivationContext(savingsGoals: []))
        #expect(saved.currencyRawValue == "GBP")
        _ = try repository.save(draft, to: created, roundUp: RoundUpActivationContext(savingsGoals: []))
        #expect(created.currencyRawValue == "GBP")
    }

    @Test func anAreaWithContentKeepsItsCurrency() throws {
        let container = try currencyContainer()
        let context = container.mainContext
        defer { withExtendedLifetime(container) {} }
        let area = BudgetGroup(name: "Haushalt")
        context.insert(area)
        #expect(!area.hasCurrencyContent)
        context.insert(Transaction(title: "Brot", amount: 2, date: .now, group: area))
        try context.save()
        #expect(area.hasCurrencyContent)

        // A limit or an allowance is an amount as well.
        let planned = BudgetGroup(name: "Geplant")
        context.insert(planned)
        #expect(!planned.hasCurrencyContent)
        planned.standardMonthlyBudget = 100
        #expect(planned.hasCurrencyContent)
        planned.standardMonthlyBudget = 0
        let limited = Budget(name: "Essen", limit: 50, group: planned)
        context.insert(limited)
        #expect(planned.hasCurrencyContent)

        let empty = BudgetGroup(name: "Leer")
        context.insert(empty)
        context.insert(FixedCost(title: "Miete", amount: 500, group: empty))
        try context.save()
        #expect(empty.hasCurrencyContent)
    }

    // MARK: - Abgleich

    private func areaCurrencyPair(supportsColumn: Bool = true) async throws -> (FakeSyncServer, FakeDevice, FakeDevice) {
        let server = FakeSyncServer()
        server.supportsAreaCurrency = supportsColumn
        let first = try FakeDevice(server: server)
        let second = try FakeDevice(server: server)
        return (server, first, second)
    }

    private func firstArea(_ device: FakeDevice) throws -> BudgetGroup {
        try #require(device.all(BudgetGroup.self).first)
    }

    /// Restoring on a new iPhone, then the first start: the area keeps the
    /// currency the account holds, and nothing is sent.
    @Test func restoreThenStartKeepsTheCurrencyOfTheAccount() async throws {
        let name = "RestoreStart-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let (server, old, fresh) = try await areaCurrencyPair()
        let area = BudgetGroup(name: "Haushalt", currencyRawValue: "EUR")
        old.context.insert(area)
        try await old.sync()

        #expect(try await AccountRestore.run(
            context: fresh.context, backend: server,
            loadState: { fresh.state }, saveState: { fresh.state = $0 },
            defaults: defaults
        ) == .restored)
        // The profile of the person says CHF.
        fresh.context.insert(UserSettings(currencyRawValue: "CHF"))
        let writes = server.areaCurrencyWrites

        #expect(try !BudgetGroupMigration.assignOwnCurrencyToAreas(in: fresh.context, defaults: defaults))
        try await fresh.sync()
        #expect(try firstArea(fresh).currencyRawValue == "EUR")
        #expect(server.areaCurrencyWrites == writes)
    }

    @Test func aStartWithoutAStoreMarksTheCarryOverAsDone() throws {
        let name = "NoStore-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        var noted = false
        let marker = SwitchMarker(isSet: { noted }, set: { noted = true })
        SwitchMemory.prepare(storeExists: true, defaults: defaults, marker: marker)
        #expect(!defaults.bool(forKey: BudgetGroupMigration.areaCurrencyKey))
        SwitchMemory.prepare(storeExists: false, defaults: defaults, marker: marker)
        #expect(defaults.bool(forKey: BudgetGroupMigration.areaCurrencyKey))
    }

    @Test func aNewAreaIsMadeWithItsCurrencyAndAnotherDeviceTakesIt() async throws {
        let (server, first, second) = try await areaCurrencyPair()
        let area = BudgetGroup(name: "Urlaub", currencyRawValue: "GBP")
        first.context.insert(area)
        try await first.sync()
        let key = SyncFormat.key(area.id)
        #expect(server.tables[.households]?[key]?.string("currency") == "GBP")

        try await second.sync()
        #expect(try firstArea(second).currencyRawValue == "GBP")
        // Nothing is sent again.
        let writes = server.areaCurrencyWrites
        try await first.sync()
        try await second.sync()
        #expect(server.areaCurrencyWrites == writes)
    }

    @Test func theOwnerChangesTheCurrencyOfAnEmptyAreaOnAllDevices() async throws {
        let (server, first, second) = try await areaCurrencyPair()
        first.context.insert(BudgetGroup(name: "Haushalt"))
        try await first.sync()
        try await second.sync()

        try firstArea(first).currencyRawValue = "USD"
        try await first.sync()
        let key = SyncFormat.key(try firstArea(first).id)
        #expect(server.tables[.households]?[key]?.string("currency") == "USD")
        try await second.sync()
        #expect(try firstArea(second).currencyRawValue == "USD")
    }

    @Test func areasOfEarlierVersionsGetTheirCurrencyFromTheOwnersDevice() async throws {
        // The server has the default for areas made before the column.
        let (server, first, second) = try await areaCurrencyPair()
        first.context.insert(BudgetGroup(name: "Haushalt"))
        try await first.sync()
        try await second.sync()
        let key = SyncFormat.key(try firstArea(first).id)
        // The migration of the owner's device gave the area what the person had.
        try firstArea(first).currencyRawValue = "USD"
        try await first.sync()
        #expect(server.tables[.households]?[key]?.string("currency") == "USD")
        try await second.sync()
        #expect(try firstArea(second).currencyRawValue == "USD")
    }

    @Test func aMemberNeverChangesTheCurrencyOfSomeoneElsesArea() async throws {
        let (server, first, second) = try await areaCurrencyPair()
        first.context.insert(BudgetGroup(name: "Gemeinsam", currencyRawValue: "GBP"))
        try await first.sync()
        let key = SyncFormat.key(try firstArea(first).id)
        server.account = "b"
        try await second.sync()
        #expect(try firstArea(second).currencyRawValue == "GBP")

        // The member's migration wrote the person's own currency into the copy.
        try firstArea(second).currencyRawValue = "USD"
        try await second.sync()
        #expect(try firstArea(second).currencyRawValue == "GBP")
        #expect(server.tables[.households]?[key]?.string("currency") == "GBP")
    }

    @Test func aServerWithoutTheColumnKeepsEverythingWorking() async throws {
        let (server, first, second) = try await areaCurrencyPair(supportsColumn: false)
        let area = BudgetGroup(name: "Urlaub", currencyRawValue: "GBP")
        first.context.insert(area)
        try await first.sync()
        let key = SyncFormat.key(area.id)
        // The area is there, without the column, and nothing failed.
        #expect(server.tables[.households]?[key] != nil)
        #expect(server.tables[.households]?[key]?["currency"] == nil)
        try await second.sync()
        #expect(try firstArea(second).name == "Urlaub")
        // Each device keeps its own value; the report has no problems.
        let report = try await first.sync()
        #expect(report.problems.isEmpty)
        #expect(area.currencyRawValue == "GBP")
        #expect(server.areaCurrencyWrites == 0)
        // Not asked again at once.
        let requests = server.areaCurrencyRequests
        try await first.sync()
        #expect(server.areaCurrencyRequests == requests)
    }

    @Test func aCurrencyThisVersionDoesNotKnowIsLeftAlone() async throws {
        let (server, first, _) = try await areaCurrencyPair()
        first.context.insert(BudgetGroup(name: "Haushalt", currencyRawValue: "USD"))
        try await first.sync()
        let key = SyncFormat.key(try firstArea(first).id)
        server.tables[.households]?[key]?["currency"] = .string("JPY")
        try await first.sync()
        #expect(try firstArea(first).currencyRawValue == "USD")
        #expect(server.tables[.households]?[key]?.string("currency") == "JPY")
    }

    @Test func theCurrencyIsNotPartOfTheAreaRowsSoItNeverBlocksTheRest() async throws {
        let (server, first, _) = try await areaCurrencyPair()
        let area = BudgetGroup(name: "Haushalt", currencyRawValue: "GBP")
        first.context.insert(area)
        try await first.sync()
        let key = SyncFormat.key(area.id)
        area.name = "Umbenannt"
        try await first.sync()
        #expect(server.tables[.households]?[key]?.string("name") == "Umbenannt")
        #expect(SyncMapping(context: first.context).rows(for: area)[.households]?[key]?["currency"] == nil)
    }
}
