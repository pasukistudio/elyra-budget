import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

/// Summen, Export, Import und Sicherung mit Währung je Bereich: nie eine
/// Mischsumme, nie eine Umrechnung.
@MainActor
extension ElyraBudgetTests {
    private func moneyContainer() throws -> ModelContainer {
        try ModelContainer(
            for: UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
            Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
            SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    private func mixedBookings(in context: ModelContext) -> (euro: BudgetGroup, pound: BudgetGroup, all: [Transaction]) {
        let euro = BudgetGroup(name: "Haushalt", currencyRawValue: "EUR")
        let pound = BudgetGroup(name: "Urlaub", currencyRawValue: "GBP")
        context.insert(euro)
        context.insert(pound)
        let all = [
            Transaction(title: "Brot", amount: 10, group: euro),
            Transaction(title: "Käse", amount: 5, group: euro),
            Transaction(title: "Tee", amount: 3, group: pound),
            Transaction(title: "Lohn", amount: 100, type: .income, group: pound)
        ]
        all.forEach(context.insert)
        return (euro, pound, all)
    }

    private func spaced(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{00A0}", with: " ").replacingOccurrences(of: "\u{202F}", with: " ")
    }

    // MARK: - Summen

    @Test func totalsOverAreasWithTwoCurrenciesGiveTwoParts() throws {
        let container = try moneyContainer()
        let (_, _, all) = mixedBookings(in: container.mainContext)
        let locale = Locale(identifier: "en_US")
        let expenses = CurrencyTotals.text(of: all, fallback: "EUR", locale: locale) {
            TransactionExportService.reportTotals(of: $0).expenses
        }
        let income = CurrencyTotals.text(of: all, fallback: "EUR", locale: locale) {
            TransactionExportService.reportTotals(of: $0).income
        }
        // EUR first, then GBP; each in its own currency, no sum of 18.
        #expect(spaced(expenses) == "€15.00 · £3.00")
        #expect(spaced(income) == "€0.00 · £100.00")
        #expect(!expenses.contains("18"))

        let groups = CurrencyTotals.grouped(all, fallback: "EUR")
        #expect(groups.map(\.code) == ["EUR", "GBP"])
        #expect(groups.map(\.transactions.count) == [2, 2])
    }

    @Test func oneCurrencyStaysAPlainAmountAndNothingFallsBackToTheShownCurrency() throws {
        let container = try moneyContainer()
        let (euro, _, _) = mixedBookings(in: container.mainContext)
        let one = (euro.transactions ?? [])
        let locale = Locale(identifier: "de_DE")
        let text = CurrencyTotals.text(of: one, fallback: "USD", locale: locale) {
            $0.reduce(Decimal.zero) { $0 + $1.amount }
        }
        #expect(spaced(text) == "15,00 €")
        let none = spaced(CurrencyTotals.text(of: [], fallback: "USD", locale: locale) { _ in 1 })
        #expect(none.hasPrefix("0,00") && none.contains("$"))
        #expect(CurrencyTotals.ordered(["XYZ", "GBP", "AAA", "EUR", "CZK"]) == ["EUR", "GBP", "CZK", "AAA", "XYZ"])
    }

    @Test func withoutASelectedAreaOnlyTheShownCurrencyIsAddedUp() throws {
        let container = try moneyContainer()
        let (euro, pound, _) = mixedBookings(in: container.mainContext)
        #expect(AreaScope.contains(euro, selected: nil, currencyCode: "EUR"))
        #expect(!AreaScope.contains(pound, selected: nil, currencyCode: "EUR"))
        #expect(AreaScope.contains(pound, selected: nil, currencyCode: "GBP"))
        // A selected area decides alone, whatever its currency.
        #expect(AreaScope.contains(pound, selected: pound, currencyCode: "EUR"))
        #expect(!AreaScope.contains(euro, selected: pound, currencyCode: "EUR"))
        #expect(AreaScope.contains(nil, selected: nil, currencyCode: "EUR"))
    }

    // MARK: - Export und Import

    @Test func theCSVNamesTheCurrencyOfEachBookingsArea() throws {
        let container = try moneyContainer()
        let (_, _, all) = mixedBookings(in: container.mainContext)
        let csv = TransactionExportService.csv(
            transactions: all, calendar: .current, currencyCode: "EUR", dialect: .english
        )
        let lines = csv.split(separator: "\n").map(String.init)
        #expect(lines[0].hasPrefix("Date,Title,Type,Amount,Currency,"))
        #expect(lines.contains { $0.contains(",Brot,") && $0.contains(",10.00,EUR,") })
        #expect(lines.contains { $0.contains(",Tee,") && $0.contains(",3.00,GBP,") })
    }

    @Test func aFileOfAPoundAreaComesBackIntoThatAreaAndNotIntoAnother() throws {
        let container = try moneyContainer()
        let (euro, pound, all) = mixedBookings(in: container.mainContext)
        let poundOnly = all.filter { $0.group === pound }
        for dialect in [CSVDialect.german, .english] {
            let csv = TransactionExportService.csv(
                transactions: poundOnly, calendar: .current, currencyCode: "GBP", dialect: dialect
            )
            let result = try TransactionImportService.parse(data: Data(csv.utf8))
            #expect(result.rows.map(\.currencyCode) == ["GBP", "GBP"])
            // Into the pound area: all in. Into the euro area: all left out.
            #expect(TransactionImportService.rowsInOtherCurrency(result.rows) { _ in pound.currencyRawValue }.isEmpty)
            #expect(TransactionImportService.rowsInOtherCurrency(result.rows) { _ in euro.currencyRawValue }.count == 2)
        }
    }

    @Test func anOlderFileWithoutTheCurrencyColumnTakesTheCurrencyOfTheArea() throws {
        let csv = "Datum;Titel;Typ;Betrag;Budget;Bereich;Notiz\n05.03.2026;Brot;Ausgabe;2,50;;;\n"
        let result = try TransactionImportService.parse(data: Data(csv.utf8))
        #expect(result.rows.count == 1)
        #expect(result.rows[0].currencyCode == nil)
        #expect(result.rows[0].amount == Decimal(string: "2.5"))
        #expect(TransactionImportService.rowsInOtherCurrency(result.rows) { _ in "GBP" }.isEmpty)
        // An empty cell is the same as no column; a code is compared in upper case.
        let mixed = """
        Date,Title,Type,Amount,Currency
        2026-03-05,A,Expense,1.00,gbp
        2026-03-05,B,Expense,1.00,
        2026-03-05,C,Expense,1.00,USD
        """
        let parsed = try TransactionImportService.parse(data: Data(mixed.utf8))
        #expect(parsed.rows.map(\.currencyCode) == ["GBP", nil, "USD"])
        let other = TransactionImportService.rowsInOtherCurrency(parsed.rows) { _ in "GBP" }
        #expect(other == [parsed.rows[2].id])
        // No area known: nothing to compare with.
        #expect(TransactionImportService.rowsInOtherCurrency(parsed.rows) { _ in nil }.isEmpty)
    }

    // MARK: - Sicherung

    @Test func aBackupKeepsTheCurrencyOfEachArea() throws {
        let container = try moneyContainer()
        let context = container.mainContext
        context.insert(UserSettings(currencyRawValue: "USD"))
        _ = mixedBookings(in: context)
        try context.save()

        let data = try ElyraBudgetBackupService.exportData(from: context)
        try ElyraBudgetBackupService.importData(data, into: context)
        let groups = try context.fetch(FetchDescriptor<BudgetGroup>())
        #expect(Dictionary(uniqueKeysWithValues: groups.map { ($0.name, $0.currencyRawValue) }) == [
            "Haushalt": "EUR", "Urlaub": "GBP"
        ])
    }

    @Test func anOlderBackupGivesItsAreasTheCurrencyOfThePersonInTheBackup() throws {
        let container = try moneyContainer()
        let context = container.mainContext
        context.insert(UserSettings(name: "Alex", currencyRawValue: "CHF"))
        context.insert(BudgetGroup(name: "Haushalt"))
        try context.save()
        let data = try ElyraBudgetBackupService.exportData(from: context)
        var root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        var groups = try #require(root["groups"] as? [[String: Any]])
        for index in groups.indices { groups[index].removeValue(forKey: "currencyRawValue") }
        root["groups"] = groups
        let older = try JSONSerialization.data(withJSONObject: root)

        let fresh = try moneyContainer()
        try ElyraBudgetBackupService.importData(older, into: fresh.mainContext)
        let restored = try fresh.mainContext.fetch(FetchDescriptor<BudgetGroup>())
        #expect(restored.map(\.currencyRawValue) == ["CHF"])
    }

    // MARK: - Betragsfeld

    @Test func theSymbolOfAnAmountFieldStandsWhereTheLanguageWritesIt() {
        let german = Locale(identifier: "de_DE")
        let english = Locale(identifier: "en_US")
        #expect(CurrencySymbolStyle(code: "EUR", locale: german) == CurrencySymbolStyle(text: "€", leads: false))
        #expect(CurrencySymbolStyle(code: "EUR", locale: english).leads)
        #expect(CurrencySymbolStyle(code: "GBP", locale: english).text == "£")
        #expect(CurrencySymbolStyle(code: "GBP", locale: german).leads == false)
        #expect(CurrencySymbolStyle(code: "USD", locale: english).text == "$")
        for currency in AppCurrency.allCases {
            #expect(!CurrencySymbolStyle(code: currency.rawValue, locale: english).text.isEmpty)
        }
    }
}
