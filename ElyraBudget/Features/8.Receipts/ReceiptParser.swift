import Foundation

/// What a receipt's text says. Whatever is not clear stays empty.
nonisolated struct ReceiptFacts: Equatable {
    var merchant: String?
    var total: Decimal?
    /// The currency code named on the receipt.
    var currency: String?
    var date: Date?
}

/// Reads total, date and merchant from the lines of a receipt, made for German
/// ones and good enough for English ones.
nonisolated enum ReceiptParser {
    static func parse(_ lines: [String], now: Date = .now, calendar: Calendar = .current) -> ReceiptFacts {
        let lines = lines
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return ReceiptFacts(
            merchant: merchant(in: lines),
            total: total(in: lines),
            currency: currency(in: lines),
            date: date(in: lines, now: now, calendar: calendar)
        )
    }

    // MARK: - Total

    /// Words before the total, the surest first. The weaker ones have to open
    /// the line: "Colgate Total" is an article, not a total. The last group is
    /// the card slip, only used if the receipt names no sum.
    private static let totalWords: [(words: [String], opensLine: Bool)] = [
        (["zu zahlen", "zahlbetrag", "gesamtbetrag", "gesamtsumme", "endbetrag", "rechnungsbetrag",
          "grand total", "amount due", "total due"], false),
        (["summe", "gesamt"], true),
        (["total"], true),
        (["betrag"], false)
    ]

    /// Lines with these never hold the total: parts of it, taxes, savings and
    /// what was handed over or given back. Found inside compounds too.
    private static let otherParts = [
        "zwischensumme", "subtotal", "sub total", "rückgeld", "rueckgeld", "wechselgeld", "zurück",
        "gegeben", "tendered", "steuer", "mwst", "netto", "rabatt", "ersparnis", "gespart",
        "vorteil", "punkte", "bonus", "payback", "savings", "trinkgeld", "pfand"
    ]

    /// The same for short words, only at the start of a word.
    private static let otherWords = ["change", "ust", "tax", "vat"]

    static func total(in lines: [String]) -> Decimal? {
        for group in totalWords {
            for (index, line) in lines.enumerated() {
                // "inkl. MwSt." says what the total holds, it is not a tax line.
                let lower = line.lowercased().replacingOccurrences(
                    of: #"(inkl|incl|einschl)\.? *(\d+([.,]\d+)? *% *)?(mwst|ust|umsatzsteuer|mehrwertsteuer|vat|tax)\.?"#,
                    with: "", options: .regularExpression
                )
                guard group.words.contains(where: { group.opensLine ? opens($0, lower) : matches($0, in: lower) }),
                      !otherParts.contains(where: lower.contains),
                      !otherWords.contains(where: { matches($0, in: lower) }) else { continue }
                if let found = amounts(in: line).last {
                    if found > 0 { return found }
                    continue
                }
                // The amount may stand on the next line, on its own.
                if index + 1 < lines.count, isAmountOnly(lines[index + 1]),
                   let found = amounts(in: lines[index + 1]).last, found > 0 {
                    return found
                }
            }
        }
        return nil
    }

    private static func opens(_ word: String, _ line: String) -> Bool {
        line.range(of: "^[^\\p{L}]*(eur[ :]+)?\(NSRegularExpression.escapedPattern(for: word))",
                   options: .regularExpression) != nil
    }

    /// The word at the start of a word: "summe" also in "Summe:" or "SUMME EUR",
    /// "ust" not in "August".
    private static func matches(_ word: String, in line: String) -> Bool {
        line.range(of: "(?<![\\p{L}])\(NSRegularExpression.escapedPattern(for: word))",
                   options: .regularExpression) != nil
    }

    private static let amountPattern =
        #"(?<![\d.,:])-?(?:\d{1,3}(?:\.\d{3})+,\d{2}|\d{1,3}(?:,\d{3})+\.\d{2}|\d{1,3}(?:['’]\d{3})+[.,]\d{2}|\d+[.,]\d{2})(?![\d:]|[.,]\d|\s?%)-?"#

    static func amounts(in line: String) -> [Decimal] {
        ranges(of: amountPattern, in: line).compactMap { range in
            var text = String(line[range])
            let negative = text.hasPrefix("-") || text.hasSuffix("-")
            text = text.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
            // The last separator is the decimal one.
            let cents = text.suffix(2)
            let whole = text.dropLast(3).filter(\.isNumber)
            guard let value = Decimal(string: "\(whole).\(cents)", locale: Locale(identifier: "en_US_POSIX"))
            else { return nil }
            return negative ? -value : value
        }
    }

    private static func isAmountOnly(_ line: String) -> Bool {
        let rest = line
            .replacingOccurrences(of: amountPattern, with: "", options: .regularExpression)
            .replacingOccurrences(of: "EUR|CHF|€|\\*|\\s", with: "", options: [.regularExpression, .caseInsensitive])
        return rest.isEmpty
    }

    private static func currency(in lines: [String]) -> String? {
        let text = lines.joined(separator: "\n").uppercased()
        // Francs first: Swiss receipts often add the total in Euro.
        if matches("chf", in: text.lowercased()) { return "CHF" }
        if text.contains("€") || matches("eur", in: text.lowercased()) { return "EUR" }
        if text.contains("£") { return "GBP" }
        return nil
    }

    // MARK: - Date

    private static func date(in lines: [String], now: Date, calendar: Calendar) -> Date? {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        // Dates of offers and best-before are not the day of the purchase.
        let other = ["gültig", "gueltig", "mindestens haltbar", "mhd", "einlös", "valid", "ab dem", "bis zum"]
        let pattern = #"(?<![\d.])(?:\d{1,2}\.\d{1,2}\.(?:20\d{2}|\d{2})|20\d{2}-\d{2}-\d{2})(?![\d])"#
        // A line that says "Datum" goes before any other date.
        let ordered = lines.filter { $0.lowercased().contains("datum") }
            + lines.filter { !$0.lowercased().contains("datum") }
        for line in ordered {
            let lower = line.lowercased()
            guard !other.contains(where: lower.contains) else { continue }
            for range in ranges(of: pattern, in: line) {
                let text = String(line[range])
                let parts = text.split(whereSeparator: { $0 == "." || $0 == "-" }).compactMap { Int($0) }
                guard parts.count == 3 else { continue }
                let iso = text.contains("-")
                var year = iso ? parts[0] : parts[2]
                if year < 100 { year += 2000 }
                // Noon, so that no time zone moves it to another day.
                let components = DateComponents(year: year, month: parts[1], day: iso ? parts[2] : parts[0], hour: 12)
                guard components.isValidDate(in: gregorian),
                      let date = gregorian.date(from: components),
                      date < now.addingTimeInterval(36 * 3600),
                      date > now.addingTimeInterval(-5 * 365 * 86_400) else { continue }
                return date
            }
        }
        return nil
    }

    // MARK: - Merchant

    /// Chains whose name is recognised wherever it stands at the top.
    private static let chains = [
        "Globus", "REWE", "EDEKA", "ALDI", "Lidl", "Kaufland", "Penny", "Netto", "dm-drogerie",
        "Rossmann", "Müller", "IKEA", "OBI", "Bauhaus", "Hornbach", "Decathlon", "MediaMarkt",
        "Saturn", "Aral", "Shell", "Esso"
    ]

    /// Lines of a receipt's head that are not a name.
    private static let notNames = [
        "kassenbon", "kassenbeleg", "beleg", "quittung", "rechnung", "bon-nr", "kasse", "filiale",
        "willkommen", "vielen dank", "kopie", "straße", "strasse", "str.", "platz", "weg ", "tel",
        "fax", "www", "http", "@", "ust", "steuer", "datum", "uhr", "summe", "eur", "receipt"
    ]

    private static func merchant(in lines: [String]) -> String? {
        let head = lines.prefix(8)
        for line in head {
            let lower = line.lowercased()
            if let chain = chains.first(where: {
                lower.range(of: "(?<![\\p{L}])\(NSRegularExpression.escapedPattern(for: $0.lowercased()))(?![\\p{L}])",
                            options: .regularExpression) != nil
            }) {
                return chain
            }
        }
        for line in head.prefix(4) {
            let lower = line.lowercased()
            guard line.filter(\.isLetter).count >= 3,
                  line.filter(\.isNumber).count < 3,
                  line.count <= 40,
                  !notNames.contains(where: lower.contains) else { continue }
            return line.trimmingCharacters(in: CharacterSet(charactersIn: "*=-_#|• "))
        }
        return nil
    }

    private static func ranges(of pattern: String, in line: String) -> [Range<String.Index>] {
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return [] }
        return expression
            .matches(in: line, range: NSRange(line.startIndex..., in: line))
            .compactMap { Range($0.range, in: line) }
    }
}
