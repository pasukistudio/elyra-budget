import Foundation
import Testing
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    @Test func everyFeaturedIconHasAReadableNameInTheIconGrid() {
        let german = Locale(identifier: "de_DE")
        let english = Locale(identifier: "en_US")
        for name in CategoryIconLibrary.budgetFeatured {
            let de = CategoryIconLibrary.displayName(for: name, locale: german)
            let en = CategoryIconLibrary.displayName(for: name, locale: english)
            #expect(!de.contains("."), "German name of \(name) is the raw symbol")
            #expect(!en.contains("."), "English name of \(name) is the raw symbol")
        }
        #expect(CategoryIconLibrary.displayName(for: "cart.fill", locale: german) == "Einkaufen")
        #expect(CategoryIconLibrary.displayName(for: "cart.fill", locale: english) == "Shopping")
        #expect(CategoryIconLibrary.displayName(for: "unknown.symbol", locale: german) == "unknown.symbol")
    }
}

@MainActor
extension ElyraBudgetTests {
    @Test func anEmptiedOptionalAmountStaysEmptyInsteadOfZero() {
        typealias Coordinator = CurrencyAmountTextField.Coordinator
        #expect(Coordinator.textAfterDeleting("0,00", allowsEmpty: true, decimalSeparator: ",") == "")
        #expect(Coordinator.textAfterDeleting("0,00", allowsEmpty: false, decimalSeparator: ",") == "0,00")
        #expect(Coordinator.textAfterDeleting("5,00", allowsEmpty: true, decimalSeparator: ",") == "5,00")
    }
}
