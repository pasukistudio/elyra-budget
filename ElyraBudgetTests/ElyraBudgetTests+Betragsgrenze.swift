import Foundation
import Testing
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    /// The account keeps amounts as numeric(14,2): at most 999.999.999.999,99.
    @Test func amountLimitMatchesTheServerColumn() {
        #expect(AmountLimit.maximum == Decimal(string: "999999999999.99", locale: Locale(identifier: "en_US_POSIX")))
        #expect(AmountLimit.isWithin(AmountLimit.maximum))
        #expect(AmountLimit.isWithin(-AmountLimit.maximum))
        #expect(!AmountLimit.isWithin(AmountLimit.maximum + Decimal(string: "0.01", locale: Locale(identifier: "en_US_POSIX"))!))
        #expect(!AmountLimit.isWithin(Decimal(string: "1000000000000", locale: Locale(identifier: "en_US_POSIX"))!))
        #expect(AmountLimit.clamped(Decimal(string: "5000000000000", locale: Locale(identifier: "en_US_POSIX"))!) == AmountLimit.maximum)
        #expect(AmountLimit.clamped(Decimal(string: "-5000000000000", locale: Locale(identifier: "en_US_POSIX"))!) == -AmountLimit.maximum)
        #expect(AmountLimit.clamped(12.5) == 12.5)
    }

    @Test(arguments: ["1000000000000", "1.000.000.000.000,00", "-1000000000000,00", "99999999999999"])
    func amountParserRejectsWhatTheServerWouldRefuse(text: String) {
        #expect(AmountParser.parse(text) == nil)
    }

    @Test(arguments: [("999.999.999.999,99", "999999999999.99"), ("-999999999999,99", "-999999999999.99")])
    func amountParserKeepsTheLargestAllowedAmount(text: String, expected: String) {
        #expect(AmountParser.parse(text) == Decimal(string: expected, locale: Locale(identifier: "en_US_POSIX")))
    }
}
