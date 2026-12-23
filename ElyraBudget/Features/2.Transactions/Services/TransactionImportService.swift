import Foundation

struct CSVImportRow: Identifiable, Hashable {
    let id = UUID()
    let date: Date
    let title: String
    let type: TransactionType
    let amount: Decimal
    let budgetName: String?
    let groupName: String?
    let note: String
    /// The code in the column "Währung"/"Currency", upper case. Nil if the file
    /// has no such column or the cell is empty: then the currency of the area applies.
    var currencyCode: String? = nil
}

/// The area a row would be booked in, for the preview.
struct CSVImportTarget: Hashable {
    let areaID: UUID?
    /// Nil if the row goes into no area.
    let name: String?
    let isArchived: Bool
}

struct CSVImportResult {
    let rows: [CSVImportRow]
    /// Zeilen, die nicht erkannt wurden (Datum, Titel oder Betrag fehlen).
    let skippedCount: Int
}

enum TransactionImportError: LocalizedError {
    case unreadableFile
    case missingHeader
    case invalidRows(Int)

    var errorDescription: String? {
        switch self {
        case .unreadableFile:
            return String(localized: "Die CSV-Datei konnte nicht gelesen werden.")
        case .missingHeader:
            return String(localized: "Die Datei enthält keine gültige Kopfzeile.")
        case .invalidRows(let count):
            return String(localized: "\(count) Zeilen konnten nicht erkannt werden. Bitte prüfe Datum, Titel und Betrag.")
        }
    }
}

enum TransactionImportService {
    nonisolated static func parse(data: Data) throws -> CSVImportResult {
        guard var text = String(data: data, encoding: .utf8)
                ?? String(data: data, encoding: .windowsCP1252) else {
            throw TransactionImportError.unreadableFile
        }
        // Excel und andere Programme setzen oft eine UTF-8-Signatur davor.
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }

        let lines = parseCSV(text)
        guard let header = lines.first else { throw TransactionImportError.missingHeader }
        let normalizedHeader = header.map(normalize)
        func column(_ names: String...) -> Int? {
            normalizedHeader.firstIndex { names.contains($0) }
        }
        guard let dateIndex = column("datum", "date"),
              let titleIndex = column("titel", "title"),
              let amountIndex = column("betrag", "amount") else {
            throw TransactionImportError.missingHeader
        }

        let typeIndex = column("typ", "type")
        let budgetIndex = column("budget")
        let groupIndex = column("bereich", "area")
        let noteIndex = column("notiz", "note")
        let currencyIndex = column("wahrung", "currency")
        var rows: [CSVImportRow] = []
        var invalidRowCount = 0

        for values in lines.dropFirst() where !values.allSatisfy({ $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            guard let date = date(at: dateIndex, values: values),
                  let title = value(at: titleIndex, values: values).map(unprotectFromFormulaInjection), !title.isEmpty,
                  let amount = amount(at: amountIndex, values: values) else {
                invalidRowCount += 1
                continue
            }

            rows.append(CSVImportRow(
                date: date,
                title: title,
                type: transactionType(at: typeIndex, values: values, amount: amount),
                amount: abs(amount),
                budgetName: optionalValue(at: budgetIndex, values: values).map(unprotectFromFormulaInjection),
                groupName: optionalValue(at: groupIndex, values: values).map(unprotectFromFormulaInjection),
                note: unprotectFromFormulaInjection(optionalValue(at: noteIndex, values: values) ?? ""),
                currencyCode: optionalValue(at: currencyIndex, values: values)?.uppercased()
            ))
        }

        guard !rows.isEmpty else {
            throw invalidRowCount > 0 ? TransactionImportError.invalidRows(invalidRowCount) : TransactionImportError.missingHeader
        }
        return CSVImportResult(rows: rows, skippedCount: invalidRowCount)
    }

    /// The area a row names, an active one before an archived one of the same
    /// name; if it names none that exists, the one on screen.
    static func targetGroup(
        named name: String?,
        in groups: [BudgetGroup],
        fallback: BudgetGroup?
    ) -> BudgetGroup? {
        guard let name else { return fallback }
        let matches = groups.filter { $0.name.caseInsensitiveCompare(name) == .orderedSame }
        return matches.first { !$0.isArchived } ?? matches.first ?? fallback
    }

    /// Rows whose currency is not the one of the area they would go into. They
    /// are left out, never converted. A row without a currency (an older file)
    /// takes the one of its area. `currencyOfArea` answers for the area of a row;
    /// nil means no area is known, so nothing can be compared.
    nonisolated static func rowsInOtherCurrency(
        _ rows: [CSVImportRow],
        currencyOfArea: (CSVImportRow) -> String?
    ) -> Set<UUID> {
        Set(rows.filter { row in
            guard let code = row.currencyCode, let area = currencyOfArea(row) else { return false }
            return code != area.uppercased()
        }.map(\.id))
    }

    /// Umkehrung von `TransactionExportService.protectFromFormulaInjection`:
    /// das Apostroph, das der Export vor Formelzeichen setzt, fällt wieder weg.
    nonisolated static func unprotectFromFormulaInjection(_ value: String) -> String {
        guard value.first == "'", let second = value.dropFirst().first, "=+-@\t\r".contains(second) else {
            return value
        }
        return String(value.dropFirst())
    }

    /// Zeilen, die einer vorhandenen Buchung gleichen: gleicher Tag, gleicher
    /// Titel (ohne Groß-/Kleinschreibung), gleicher Betrag und gleiche Art.
    /// So fällt auf, wenn dieselbe Datei zweimal importiert wird.
    static func likelyDuplicates(
        _ rows: [CSVImportRow],
        existing: [Transaction],
        calendar: Calendar = .current
    ) -> Set<UUID> {
        func key(_ date: Date, _ title: String, _ amount: Decimal, _ type: TransactionType) -> String {
            let day = calendar.dateComponents([.year, .month, .day], from: date)
            let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
                .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            return "\(day.year ?? 0)-\(day.month ?? 0)-\(day.day ?? 0)|\(name)|\(abs(amount))|\(type.rawValue)"
        }
        // A rounded-up booking is also known by the amount that was typed in.
        var known = Set(existing.map { key($0.localDate(in: calendar), $0.title, $0.amount, $0.type) })
        for transaction in existing {
            if let original = transaction.roundUpOriginalAmount {
                known.insert(key(transaction.localDate(in: calendar), transaction.title, original, transaction.type))
            }
        }
        return Set(rows.filter { known.contains(key($0.date, $0.title, $0.amount, $0.type)) }.map(\.id))
    }

    /// Erkennt das Trennzeichen an der Kopfzeile; hat sie keines, entscheiden
    /// die ersten Zeilen mehrheitlich. Zeichen in Anführungszeichen zählen nicht.
    nonisolated static func detectSeparator(in text: String) -> Character {
        let text = normalizingLineEndings(text)
        let candidates: [Character] = [";", ",", "\t"]
        var lineCounts: [[Character: Int]] = [[:]]
        var quoted = false
        for character in text {
            if character == "\"" {
                quoted.toggle()
            } else if character == "\n" && !quoted {
                if lineCounts.count >= 6 { break }
                lineCounts.append([:])
            } else if !quoted, candidates.contains(character) {
                lineCounts[lineCounts.count - 1][character, default: 0] += 1
            }
        }

        func best(_ counts: [Character: Int]) -> Character? {
            // Bei Gleichstand gewinnt die Reihenfolge der Kandidaten.
            candidates.filter { (counts[$0] ?? 0) > 0 }
                .max { (counts[$0] ?? 0) < (counts[$1] ?? 0) }
        }
        if let header = best(lineCounts[0]) { return header }
        var total: [Character: Int] = [:]
        for counts in lineCounts {
            for (key, value) in counts { total[key, default: 0] += value }
        }
        return best(total) ?? ","
    }

    /// Macht aus CRLF und einzelnem CR ein LF. Swift zählt "\r\n" als *ein*
    /// Zeichen, das weder "\n" noch "\r" ist; ohne diesen Schritt bliebe eine
    /// Windows-Datei eine einzige Zeile.
    nonisolated static func normalizingLineEndings(_ text: String) -> String {
        var result = String.UnicodeScalarView()
        var previousWasCR = false
        for scalar in text.unicodeScalars {
            if scalar == "\r" {
                result.append("\n")
                previousWasCR = true
            } else {
                if !(scalar == "\n" && previousWasCR) { result.append(scalar) }
                previousWasCR = false
            }
        }
        return String(result)
    }

    private nonisolated static func parseCSV(_ text: String) -> [[String]] {
        let text = normalizingLineEndings(text)
        let separator = detectSeparator(in: text)
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        var characters = Array(text)
        characters.append("\n")

        var index = 0
        while index < characters.count {
            let character = characters[index]
            if character == "\"" {
                if quoted, index + 1 < characters.count, characters[index + 1] == "\"" {
                    field.append("\"")
                    index += 1
                } else if quoted {
                    quoted = false
                } else if field.allSatisfy(\.isWhitespace),
                          closesQuotedField(characters, openedAt: index, separator: separator) {
                    quoted = true
                } else {
                    // A lone quote, as in 12" Pizza, is part of the text. Read
                    // as an opening one it would swallow the following rows.
                    field.append("\"")
                }
            } else if character == separator && !quoted {
                row.append(field)
                field = ""
            } else if character == "\n" && !quoted {
                row.append(field.trimmingCharacters(in: .newlines))
                rows.append(row)
                row = []
                field = ""
            } else if character != "\r" {
                field.append(character)
            }
            index += 1
        }
        return rows
    }

    /// A quote opens a quoted field only if the next single quote ends that
    /// field: nothing but spaces up to a separator or the end of the line.
    private nonisolated static func closesQuotedField(
        _ characters: [Character],
        openedAt start: Int,
        separator: Character
    ) -> Bool {
        var index = start + 1
        while index < characters.count {
            guard characters[index] == "\"" else {
                index += 1
                continue
            }
            var next = index + 1
            if next < characters.count, characters[next] == "\"" {
                index += 2
                continue
            }
            while next < characters.count, characters[next] != separator,
                  characters[next] != "\n", characters[next].isWhitespace {
                next += 1
            }
            return next == characters.count || characters[next] == separator || characters[next] == "\n"
        }
        return false
    }

    private nonisolated static func normalize(_ value: String) -> String {
        value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .folding(options: .diacriticInsensitive, locale: .current)
    }

    private nonisolated static func value(at index: Int, values: [String]) -> String? {
        guard values.indices.contains(index) else { return nil }
        return values[index].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private nonisolated static func optionalValue(at index: Int?, values: [String]) -> String? {
        guard let index, let value = value(at: index, values: values), !value.isEmpty else { return nil }
        return value
    }

    private nonisolated static func date(at index: Int, values: [String]) -> Date? {
        guard let value = value(at: index, values: values) else { return nil }
        // Vierstellige Jahre zuerst; "07.03.26" darf nicht als Jahr 26 gelten.
        let formats = [
            "yyyy-MM-dd'T'HH:mm:ssZ", "yyyy-MM-dd", "dd.MM.yyyy", "d.M.yyyy",
            "dd/MM/yyyy", "d/M/yyyy", "dd-MM-yyyy", "dd.MM.yy", "d.M.yy"
        ]
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.timeZone = .current
        formatter.isLenient = false
        let calendar = Calendar(identifier: .gregorian)
        for format in formats {
            formatter.dateFormat = format
            if let date = formatter.date(from: value),
               calendar.component(.year, from: date) >= 1900 {
                return date
            }
        }
        return ISO8601DateFormatter().date(from: value)
    }

    private nonisolated static func amount(at index: Int, values: [String]) -> Decimal? {
        guard let value = value(at: index, values: values) else { return nil }
        return AmountParser.parse(value)
    }

    /// Eine Typ-Spalte hat Vorrang. Fehlt sie oder ist sie leer/unbekannt,
    /// entscheidet das Vorzeichen: negativ = Ausgabe, positiv = Einnahme.
    private nonisolated static func transactionType(at index: Int?, values: [String], amount: Decimal) -> TransactionType {
        if let index, let raw = value(at: index, values: values)?.lowercased(), !raw.isEmpty {
            if raw.contains("income") || raw.contains("einnah") { return .income }
            if raw.contains("refund") || raw.contains("erstatt") { return .refund }
            if raw.contains("expense") || raw.contains("ausgab") { return .expense }
        }
        return amount < 0 ? .expense : .income
    }
}
