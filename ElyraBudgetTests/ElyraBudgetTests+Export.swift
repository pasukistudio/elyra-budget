import Foundation
import SwiftData
import Testing
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    @Test func exportDateIsFixedGermanFormat() {
        var components = DateComponents()
        components.year = 2026
        components.month = 3
        components.day = 7
        components.hour = 12
        let date = Calendar(identifier: .gregorian).date(from: components)!
        #expect(TransactionExportService.exportDate(date) == "07.03.2026")
    }

    @Test func exportAmountIsFormattedWithCurrency() {
        let text = TransactionExportService.formatAmount(Decimal(string: "1234.5")!, currencyCode: "EUR")
        #expect(text.contains("1.234,50"))
        #expect(text.contains("€"))
    }

    @Test(arguments: [("=SUMME(A1)", "'=SUMME(A1)"), ("+49 170", "'+49 170"), ("-Miete", "'-Miete"),
                      ("@home", "'@home"), ("Miete", "Miete"), ("", "")])
    func exportProtectsTextFromFormulaInjection(input: String, expected: String) {
        #expect(TransactionExportService.protectFromFormulaInjection(input) == expected)
    }

    @Test func exportCSVKeepsNegativeAmountsAndProtectsTextFields() throws {
        let container = try ModelContainer(
            for: Schema([
                UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
                Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
                SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self
            ]),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
        let transaction = Transaction(title: "=HYPERLINK(\"x\")", amount: -5, note: "@a")
        container.mainContext.insert(transaction)
        let csv = TransactionExportService.csv(
            transactions: [transaction], calendar: .current, currencyCode: "EUR"
        )
        let line = csv.split(separator: "\n")[1]
        #expect(line.contains("'=HYPERLINK"))
        #expect(line.contains(";-5,00;"))
        #expect(line.contains("'@a"))
    }
}
