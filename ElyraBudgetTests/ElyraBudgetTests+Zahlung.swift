import Foundation
import SwiftData
import SwiftUI
import Testing
import UIKit
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    @Test(arguments: [
        ("12,50 €", "12.50", ["EUR"]),
        ("12,50\u{00A0}€", "12.50", ["EUR"]),
        ("€12.50", "12.50", ["EUR"]),
        ("1.234,56 EUR", "1234.56", ["EUR"]),
        ("-€4,99", "4.99", ["EUR"]),
        ("US$ 1,234.56", "1234.56", ["USD"]),
        ("$4.99", "4.99", ["USD"]),
        ("CHF 1’200.00", "1200", ["CHF"]),
        ("Fr.12.50", "12.50", ["CHF"]),
        ("12,50 Fr.", "12.50", ["CHF"]),
        ("129 kr", "129", ["SEK", "NOK", "DKK"]),
        ("12,50 zł", "12.50", ["PLN"]),
        ("TRY 80,00", "80", [String]()),
        ("R$ 10,00", "10", [String]())
    ])
    func paymentAmountReadsSignAndCode(text: String, value: String, currencies: [String]) {
        let amount = PaymentAmount.parse(text, locale: Locale(identifier: "de_DE"))
        #expect(amount.value == Decimal(string: value, locale: Locale(identifier: "en_US_POSIX")))
        #expect(amount.currencies == Set(currencies))
    }

    @Test func bareSignMeansTheRegionsOwnCurrency() {
        #expect(PaymentAmount.parse("$5", locale: Locale(identifier: "en_AU")).currencies == ["AUD"])
        #expect(PaymentAmount.parse("5 kr", locale: Locale(identifier: "da_DK")).currencies == ["DKK"])
    }

    @Test func amountWithoutCurrencyIsPointedOut() {
        let payment = PaymentPrefill(amountText: "12,50", merchant: nil, cardName: nil, date: nil)
        #expect(payment.amount(for: "EUR") == Decimal(string: "12.5"))
        #expect(payment.amountNotice(for: "EUR") != nil)
    }

    @Test func paymentAmountWithoutCurrencyOrValue() {
        #expect(PaymentAmount.parse("12,50") == PaymentAmount(value: Decimal(string: "12.5"), currencies: nil))
        #expect(PaymentAmount.parse("") == PaymentAmount(value: nil, currencies: nil))
        #expect(PaymentAmount.parse("Betrag").value == nil)
        #expect(PaymentAmount.parse("0,00 €").value == nil)
    }

    @Test func paymentPrefillKeepsForeignAmountsOut() {
        let payment = PaymentPrefill(amountText: "$12.00", merchant: " Café ", cardName: nil, date: nil)
        #expect(payment.title == "Café")
        #expect(payment.note.isEmpty)
        #expect(payment.amount(for: "USD") == 12)
        #expect(payment.amountNotice(for: "USD") == nil)
        #expect(payment.amount(for: "EUR") == nil)
        #expect(payment.amountNotice(for: "EUR") != nil)
    }

    @Test func paymentPrefillSaysWhatIsMissing() {
        let empty = PaymentPrefill(amountText: nil, merchant: nil, cardName: "", date: nil)
        #expect(empty.title.isEmpty)
        #expect(empty.amount(for: "EUR") == nil)
        #expect(empty.amountNotice(for: "EUR") == nil)
        let unreadable = PaymentPrefill(amountText: "abc", merchant: nil, cardName: nil, date: nil)
        #expect(unreadable.amountNotice(for: "EUR") != nil)
    }

    @Test func paymentPrefillPicksTheAreaOfItsCurrency() {
        let euro = BudgetGroup(name: "Privat", currencyRawValue: "EUR")
        let dollar = BudgetGroup(name: "Reise", currencyRawValue: "USD")
        let groups = [euro, dollar]
        func payment(_ text: String) -> PaymentPrefill {
            PaymentPrefill(amountText: text, merchant: nil, cardName: nil, date: nil)
        }
        #expect(payment("5 €").area(selected: dollar, among: groups) === euro)
        #expect(payment("$5").area(selected: euro, among: groups) === dollar)
        #expect(payment("5").area(selected: dollar, among: groups) === dollar)
        #expect(payment("5 £").area(selected: dollar, among: groups) === dollar)
    }

    @Test func paymentPrefillProposesTheBudgetOfTheSameMerchant() {
        let group = BudgetGroup(name: "Privat", currencyRawValue: "EUR")
        let food = Budget(name: "Essen", group: group)
        let fun = Budget(name: "Freizeit", group: group)
        let older = Transaction(title: "REWE", date: .distantPast, budget: fun, group: group)
        let newer = Transaction(title: "Rewe", date: .now, budget: food, group: group)
        let payment = PaymentPrefill(amountText: "5 €", merchant: "rewe", cardName: nil, date: nil)
        #expect(payment.budget(in: group, from: [older, newer]) === food)
        food.isArchived = true
        #expect(payment.budget(in: group, from: [older, newer]) === fun)
        #expect(payment.budget(in: group, from: []) == nil)
    }

    /// The action only hands over, and the editor opens on top, also a second
    /// one over the first. Nothing is saved.
    @Test func paymentFromTheShortcutOpensAnEditorAndSavesNothing() async throws {
        // Its editor takes the keyboard: not while a focus test watches it.
        try await WindowGate.shared.run { try await checkPaymentFromTheShortcut() }
    }

    private func checkPaymentFromTheShortcut() async throws {
        let container = try ModelContainer(
            for: UserSettings.self, BudgetGroup.self, Budget.self, ElyraBudget.Transaction.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let group = BudgetGroup(name: "Privat", currencyRawValue: "EUR")
        container.mainContext.insert(group)
        try container.mainContext.save()

        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        // Own inbox and window: the running app and other tests that open a
        // window at the same time must not take over the payments.
        let inbox = PaymentInbox()
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(
            rootView: Color.clear
                .paymentCapture(
                    ready: true, selectedGroup: group, accent: .blue, colorScheme: nil,
                    inbox: inbox,
                    presenter: { [weak window] in
                        var controller = window?.rootViewController
                        while let presented = controller?.presentedViewController {
                            controller = presented
                        }
                        return controller
                    }
                )
                .environment(ProAccessManager())
                .modelContainer(container)
        )
        window.isHidden = false
        defer { window.isHidden = true }

        for merchant in ["Bäcker", "Kiosk"] {
            var intent = LogExpenseIntent()
            intent.amount = "3,20 €"
            intent.merchant = merchant
            _ = try await PaymentInbox.$override.withValue(inbox) { try await intent.perform() }
        }

        func openEditors() -> Int {
            var count = 0
            var controller = window.rootViewController?.presentedViewController
            while let current = controller {
                count += 1
                controller = current.presentedViewController
            }
            return count
        }
        for _ in 0..<100 where openEditors() < 2 {
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(openEditors() == 2)
        #expect(inbox.pending.isEmpty)
        try await Task.sleep(for: .seconds(1))
        #expect(try container.mainContext.fetchCount(FetchDescriptor<ElyraBudget.Transaction>()) == 0)
    }
}
