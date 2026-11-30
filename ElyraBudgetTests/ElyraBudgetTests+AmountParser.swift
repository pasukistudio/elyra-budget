import Foundation
import Testing
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    @Test(arguments: [
        ("1.234,56", "1234.56"), ("1,234.56", "1234.56"), ("12,50", "12.50"),
        ("1800.50", "1800.50"), ("1.800", "1800"), ("1,800", "1800"),
        ("1.234.567", "1234567"), ("-48,60 €", "-48.60"), ("0,125", "0.125"),
        ("CHF 1'200.00", "1200"), ("850", "850")
    ])
    func amountParserReadsGermanAndEnglishNotation(text: String, expected: String) {
        #expect(AmountParser.parse(text) == Decimal(string: expected, locale: Locale(identifier: "en_US_POSIX")))
    }

    @Test(arguments: ["", "abc", "12abc", ",", "-"])
    func amountParserRejectsNonAmounts(text: String) {
        #expect(AmountParser.parse(text) == nil)
    }
}
