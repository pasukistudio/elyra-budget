import Foundation

/// The amount of a payment as the Shortcuts app hands it over: text that may
/// carry a currency sign or code ("12,50 €", "$4.99", "CHF 1’200.00").
struct PaymentAmount: Equatable {
    /// Missing when the text holds no amount above zero.
    let value: Decimal?
    /// The currencies the sign or code can stand for. Nil without one, empty
    /// for one the app does not keep.
    let currencies: Set<String>?

    static func parse(_ text: String, locale: Locale = .current) -> PaymentAmount {
        // Spaces and invisible direction marks come with formatted amounts.
        let ignored = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
        let cleaned = String(String.UnicodeScalarView(text.unicodeScalars.filter { !ignored.contains($0) }))
        let numberCharacters = Set("0123456789.,+-\u{2212}'’")

        // What is left around the number is the currency.
        guard let first = cleaned.firstIndex(where: \.isNumber),
              let last = cleaned.lastIndex(where: \.isNumber) else {
            return PaymentAmount(value: nil, currencies: nil)
        }
        var start = first
        var end = cleaned.index(after: last)
        // A sign or a separator that belongs to the number: "-,50", "12,50-".
        while start > cleaned.startIndex, numberCharacters.contains(cleaned[cleaned.index(before: start)]) {
            start = cleaned.index(before: start)
        }
        while end < cleaned.endIndex, numberCharacters.contains(cleaned[end]) {
            end = cleaned.index(after: end)
        }
        var number = String(cleaned[start..<end])
        var marker = String(cleaned[..<start]) + String(cleaned[end...])
        // The sign can stand in front of the currency: "-€12.50".
        let sign = CharacterSet(charactersIn: "+-\u{2212}")
        marker = marker.trimmingCharacters(in: sign)
        // "Fr.12.50": the point belongs to the abbreviation.
        if marker.lowercased() == "fr", number.hasPrefix(".") { number.removeFirst() }
        marker = marker.trimmingCharacters(in: CharacterSet(charactersIn: "."))

        let amount = AmountParser.parse(number).map { abs($0) }
        return PaymentAmount(
            value: amount.flatMap { $0 > 0 ? $0 : nil },
            currencies: marker.isEmpty ? nil : currencies(for: marker, locale: locale)
        )
    }

    private static func currencies(for marker: String, locale: Locale) -> Set<String> {
        let own = locale.currency?.identifier.uppercased() ?? ""
        let upper = marker.uppercased()
        if AppCurrency(rawValue: upper) != nil { return [upper] }
        switch upper {
        case "€": return ["EUR"]
        // A bare sign is how a region writes its own dollar; any other one
        // comes with letters, except the US dollar.
        case "$": return ["USD", "CAD", "AUD", "NZD"].contains(own) ? [own] : ["USD"]
        case "US$": return ["USD"]
        case "CA$", "C$": return ["CAD"]
        case "A$", "AU$": return ["AUD"]
        case "NZ$": return ["NZD"]
        case "£": return ["GBP"]
        case "FR": return ["CHF"]
        case "KR": return ["SEK", "NOK", "DKK"].contains(own) ? [own] : ["SEK", "NOK", "DKK"]
        case "ZŁ": return ["PLN"]
        case "KČ": return ["CZK"]
        default: return []
        }
    }
}

/// What a payment or a shared receipt fills into a new booking. Nothing of it is saved until the
/// person confirms the editor.
struct PaymentPrefill: Equatable {
    let title: String
    let note: String
    let date: Date
    let amount: PaymentAmount
    /// The amount as received, to show it when it is not taken over.
    let amountText: String
    /// The shared file in the inbox, attached when the editor opens.
    var receipt: URL?
    /// False if a receipt named no date; today stands in then.
    var dateRecognized = true
    /// The entry in the queue, removed once the editor is closed.
    var queueID: UUID?

    init(amountText: String?, merchant: String?, cardName: String?, date: Date?, now: Date = .now) {
        let text = amountText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.amountText = text
        amount = PaymentAmount.parse(text)
        title = merchant?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let card = cardName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        note = card.isEmpty ? "" : String(localized: "Karte: \(card)")
        self.date = date ?? now
    }

    init(entry: PaymentQueue.Entry) {
        self.init(amountText: entry.amountText, merchant: entry.merchant, cardName: entry.cardName, date: entry.date)
        queueID = entry.id
    }

    init(receipt: URL, facts: ReceiptFacts, now: Date = .now) {
        self.receipt = receipt
        title = facts.merchant ?? ""
        note = ""
        date = facts.date ?? now
        dateRecognized = facts.date != nil
        amount = PaymentAmount(value: facts.total, currencies: facts.currency.map { [$0] })
        amountText = facts.total.map { total in
            [total.formatted(.number.precision(.fractionLength(2))), facts.currency]
                .compactMap { $0 }.joined(separator: " ")
        } ?? ""
    }

    /// Whether the amount can be taken over into an area with this currency.
    /// Without a sign or code it is read as the area's currency.
    func fits(currencyCode: String) -> Bool {
        amount.currencies?.contains(currencyCode) ?? true
    }

    /// The amount to fill in; none for another currency, nothing is converted.
    func amount(for currencyCode: String) -> Decimal? {
        fits(currencyCode: currencyCode) ? amount.value : nil
    }

    /// What the editor says about an amount it did not take over.
    func amountNotice(for currencyCode: String) -> String? {
        if !fits(currencyCode: currencyCode) {
            return String(localized: "Bezahlt wurde „\(amountText)“. Dieser Bereich wird in \(currencyCode) geführt, umgerechnet wird nicht. Trage den Betrag in \(currencyCode) ein.")
        }
        if amount.value == nil, !amountText.isEmpty {
            return String(localized: "Aus „\(amountText)“ ließ sich kein Betrag lesen. Trage ihn selbst ein.")
        }
        if receipt != nil, amount.value == nil {
            return String(localized: "Auf dem Beleg wurde kein Betrag erkannt. Trage ihn selbst ein.")
        }
        if amount.value != nil, amount.currencies == nil {
            return String(localized: "Der Betrag kam ohne Währung und steht hier als \(currencyCode). Bitte prüfe ihn.")
        }
        return nil
    }

    /// The area on screen, unless the payment's currency only fits another one.
    func area(selected: BudgetGroup?, among groups: [BudgetGroup]) -> BudgetGroup? {
        let active = groups.filter { !$0.isArchived }
        let candidates = [selected].compactMap { $0 }.filter { !$0.isArchived } + active
        return candidates.first { fits(currencyCode: $0.currencyRawValue) } ?? candidates.first
    }

    /// The budget of the last expense at the same merchant in this area.
    func budget(in group: BudgetGroup?, from transactions: [Transaction]) -> Budget? {
        guard let group, !title.isEmpty else { return nil }
        return transactions
            .filter {
                $0.effectiveGroup === group
                    && $0.typeRawValue == TransactionType.expense.rawValue
                    && $0.budget?.ifActive?.group === group
                    && $0.title.localizedCaseInsensitiveCompare(title) == .orderedSame
            }
            .max { $0.date < $1.date }?
            .budget
    }
}
