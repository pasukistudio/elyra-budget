import Foundation
import Testing
@testable import ElyraBudget

/// The rate of an installment plan as typed or pasted, to cents.
@MainActor
extension ElyraBudgetTests {
    private func rate(_ text: String, _ separator: String = ",") -> Decimal? {
        InstallmentForm.rate(from: text, decimalSeparator: separator)
    }

    private func amount(_ text: String) -> Decimal {
        Decimal(string: text, locale: Locale(identifier: "en_US_POSIX"))!
    }

    @Test func theRateIsRoundedToCents() {
        #expect(rate("33,335") == amount("33.34"))
        #expect(rate("33,334") == amount("33.33"))
        #expect(rate("33.335", ".") == amount("33.34"))
        #expect(rate("50") == 50)
        #expect(rate("12,") == 12)
        #expect(rate("") == nil)
    }

    @Test func aPastedAmountWithThousandsStaysWhole() {
        #expect(rate("1.234,56") == amount("1234.56"))
        #expect(rate("1,234.56", ".") == amount("1234.56"))
        #expect(rate("1.234") == 1234)
        #expect(rate("1 234,56 €") == amount("1234.56"))
        #expect(rate("abc") == nil)
    }
}
