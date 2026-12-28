import Foundation
import CoreGraphics
import CoreText

#if canImport(UIKit)
import UIKit
#endif

enum TransactionExportFormat {
    case csv
    case pdf

    var fileExtension: String {
        switch self {
        case .csv: "csv"
        case .pdf: "pdf"
        }
    }
}

/// Layout of the CSV file. It follows the app language so the file opens
/// correctly in the spreadsheet program that matches it: German uses a
/// semicolon, a decimal comma and day.month.year; every other language uses a
/// comma, a decimal point and ISO dates. The import reads both.
nonisolated struct CSVDialect: Equatable {
    let separator: Character
    let decimalSeparator: String
    let dateFormat: String
    let dateLocale: String
    let isGerman: Bool

    static let german = CSVDialect(
        separator: ";", decimalSeparator: ",", dateFormat: "dd.MM.yyyy", dateLocale: "de_DE", isGerman: true
    )
    static let english = CSVDialect(
        separator: ",", decimalSeparator: ".", dateFormat: "yyyy-MM-dd", dateLocale: "en_US_POSIX", isGerman: false
    )

    static var current: CSVDialect {
        Locale.current.language.languageCode?.identifier == "de" ? .german : .english
    }

    /// Column titles. The import accepts the German and the English ones.
    var header: [String] {
        isGerman
            ? ["Datum", "Titel", "Typ", "Betrag", "Währung", "Budget", "Bereich", "Notiz"]
            : ["Date", "Title", "Type", "Amount", "Currency", "Budget", "Area", "Note"]
    }
}

enum TransactionExportService {
    static func write(
        transactions: [Transaction],
        month: Date,
        currencyCode: String,
        format: TransactionExportFormat
    ) throws -> URL {
        let calendar = Calendar.autoupdatingCurrent
        let monthTitle = month.formatted(.dateTime.month(.wide).year())
        let year = calendar.component(.year, from: month)
        let monthNumber = calendar.component(.month, from: month)
        let fileName = String(format: "Elyra-Budget-%04d-%02d", year, monthNumber)
        let fileManager = FileManager.default
        let exportDirectory = fileManager.urls(
            for: .cachesDirectory,
            in: .userDomainMask
        )[0].appendingPathComponent("ElyraBudgetExports", isDirectory: true)
        try fileManager.createDirectory(
            at: exportDirectory,
            withIntermediateDirectories: true
        )

        let url = exportDirectory.appendingPathComponent(
            "\(fileName).\(format.fileExtension)",
            isDirectory: false
        )

        if fileManager.fileExists(atPath: url.path) {
            try fileManager.removeItem(at: url)
        }

        switch format {
        case .csv:
            let content = csv(
                transactions: transactions,
                calendar: calendar,
                currencyCode: currencyCode
            )
            // The signature tells Excel that the file is UTF-8, so umlauts
            // and "€" come out right.
            guard let data = ("\u{FEFF}" + content).data(using: .utf8) else {
                throw ExportError.csvEncodingFailed
            }
            try data.write(to: url, options: .atomic)
        case .pdf:
            #if canImport(UIKit)
            let data = pdf(
                transactions: transactions,
                monthTitle: monthTitle,
                currencyCode: currencyCode
            )
            try data.write(to: url, options: .atomic)
            #else
            // Der Mac schreibt bisher nur CSV.
            throw ExportError.fileWriteFailed
            #endif
        }

        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory),
              !isDirectory.boolValue else {
            throw ExportError.fileWriteFailed
        }

        return url
    }

    static func csv(
        transactions: [Transaction],
        calendar: Calendar,
        currencyCode: String,
        dialect: CSVDialect = .current
    ) -> String {
        var rows = [dialect.header.joined(separator: String(dialect.separator))]
        rows += transactions
            .sorted { $0.date < $1.date }
            .map { transaction in
                [
                    exportDate(transaction.localDate(), dialect: dialect),
                    protectFromFormulaInjection(transaction.title),
                    protectFromFormulaInjection(transaction.type.title),
                    exportAmount(transaction.amount, dialect: dialect),
                    // The currency of the area the booking is in.
                    CurrencyTotals.code(of: transaction, fallback: currencyCode),
                    protectFromFormulaInjection(transaction.budget?.name ?? ""),
                    protectFromFormulaInjection(transaction.effectiveGroup?.name ?? ""),
                    protectFromFormulaInjection(transaction.note)
                ]
                .map { escapeCSV($0, separator: dialect.separator) }
                .joined(separator: String(dialect.separator))
            }
        return rows.joined(separator: "\n") + "\n"
    }

    #if canImport(UIKit)
    private static func pdf(
        transactions: [Transaction],
        monthTitle: String,
        currencyCode: String
    ) -> Data {
        // A4. Die Größe gilt für jede Seite; im Seiten-Wörterbuch würde ein
        // CGRect ignoriert und die Seite 612 × 792 (US Letter) groß.
        var pageRect = CGRect(x: 0, y: 0, width: 595, height: 842)
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &pageRect, nil) else {
            return Data()
        }

        context.beginPDFPage(nil)

        var y: CGFloat = 800
        let left: CGFloat = 40
        let right: CGFloat = 555

        func attributed(_ text: String, bold: Bool = false, size: CGFloat = 10) -> NSAttributedString {
            let fontName = bold ? "Helvetica-Bold" : "Helvetica"
            let font = CTFontCreateWithName(fontName as CFString, size, nil)
            return NSAttributedString(string: text, attributes: [.font: font])
        }

        /// The text broken into lines no wider than `width`.
        func wrap(_ text: NSAttributedString, width: CGFloat) -> [CTLine] {
            let typesetter = CTTypesetterCreateWithAttributedString(text)
            var lines: [CTLine] = []
            var start = 0
            while start < text.length {
                let count = max(1, CTTypesetterSuggestLineBreak(typesetter, start, Double(width)))
                lines.append(CTTypesetterCreateLine(typesetter, CFRange(location: start, length: count)))
                start += count
            }
            return lines
        }

        func place(_ line: CTLine, x: CGFloat) {
            context.textPosition = CGPoint(x: x, y: y)
            CTLineDraw(line, context)
        }

        func beginNextPage() {
            context.endPDFPage()
            context.beginPDFPage(nil)
            y = 800
        }

        func draw(_ text: String, bold: Bool = false, size: CGFloat = 10) {
            let lines = wrap(attributed(text, bold: bold, size: size), width: right - left)
            for (index, line) in lines.enumerated() {
                place(line, x: left)
                y -= index == lines.count - 1 ? size + 10 : size + 4
            }
        }

        /// One booking in columns. A long title wraps inside its own column,
        /// so type and amount stay on the page.
        func draw(date: String, title: String, type: String, amount: String) {
            let titleX: CGFloat = 105
            let gap: CGFloat = 8
            let amountLine = CTLineCreateWithAttributedString(attributed(amount))
            let amountX = right - CGFloat(CTLineGetTypographicBounds(amountLine, nil, nil, nil))
            // A very wide amount moves the type column, not off the page.
            let typeX = min(378, amountX - gap - 80)
            let titleLines = wrap(attributed(title), width: typeX - gap - titleX)

            // A wrapped booking stays on one page as long as it fits on one.
            let height = CGFloat(max(titleLines.count - 1, 0)) * 14
            if y - height < 42, y < 800 {
                beginNextPage()
            }
            place(CTLineCreateWithAttributedString(attributed(date)), x: left)
            place(CTLineCreateWithAttributedString(attributed(type)), x: typeX)
            place(amountLine, x: amountX)
            for (index, line) in titleLines.enumerated() {
                if index > 0 {
                    y -= 14
                    if y < 42 {
                        beginNextPage()
                    }
                }
                place(line, x: titleX)
            }
            y -= 20
        }

        draw(String(localized: "Elyra Budget – Buchungen"), bold: true, size: 20)
        draw(monthTitle, size: 10)

        // One total per currency; amounts of different currencies are never added.
        let incomeText = CurrencyTotals.text(of: transactions, fallback: currencyCode) { reportTotals(of: $0).income }
        let expensesText = CurrencyTotals.text(of: transactions, fallback: currencyCode) { reportTotals(of: $0).expenses }
        draw(String(localized: "Einnahmen: \(incomeText)    Ausgaben: \(expensesText)"), bold: true)

        for transaction in transactions.sorted(by: { $0.date < $1.date }) {
            draw(
                date: exportDate(transaction.localDate()),
                title: transaction.title,
                type: transaction.type.title,
                amount: formatAmount(transaction.amount, currencyCode: CurrencyTotals.code(of: transaction, fallback: currencyCode))
            )
        }

        // The file is only complete after the last page is ended and the PDF is
        // closed. This has to happen before the data is returned: a `defer`
        // would run after the (still unfinished) data was copied.
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }
    #endif

    /// What the report states as income and expenses. Expenses are what the
    /// bookings take from their budgets, like the overview shows: refunds
    /// reduce them, and the part a savings goal paid does not count.
    nonisolated static func reportTotals(of transactions: [Transaction]) -> (income: Decimal, expenses: Decimal) {
        var income = Decimal.zero
        var expenses = Decimal.zero
        for transaction in transactions {
            if transaction.type == .income {
                income += abs(transaction.amount)
            } else {
                expenses += transaction.effectiveBudgetImpact
            }
        }
        return (income, expenses)
    }

    /// Festes Datumsformat je Dateiaufbau (Deutsch: 07.03.2026, sonst 2026-03-07),
    /// unabhängig von der Geräteregion.
    nonisolated static func exportDate(_ date: Date, dialect: CSVDialect = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: dialect.dateLocale)
        formatter.dateFormat = dialect.dateFormat
        return formatter.string(from: date)
    }

    /// Betrag für die CSV-Datei mit Dezimalkomma und ohne Tausenderpunkt,
    /// z. B. "1234,50". Deutsches Excel liest ihn so als Zahl, und der
    /// eigene Import liest ihn wieder ein.
    nonisolated static func exportAmount(_ amount: Decimal, dialect: CSVDialect = .current) -> String {
        amount.formatted(
            .number
                .locale(Locale(identifier: dialect.isGerman ? "de_DE" : "en_US"))
                .grouping(.never)
                .precision(.fractionLength(2))
        )
    }

    /// Betrag mit Währung, z. B. "1.234,50 €".
    nonisolated static func formatAmount(
        _ amount: Decimal,
        currencyCode: String,
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        amount.formatted(.currency(code: currencyCode).locale(locale))
    }

    /// Textfelder, die Tabellenprogramme als Formel lesen würden, bekommen ein
    /// Apostroph vorangestellt. Betragsspalten laufen nicht hierdurch.
    nonisolated static func protectFromFormulaInjection(_ value: String) -> String {
        guard let first = value.first, "=+-@\t\r".contains(first) else { return value }
        return "'" + value
    }

    private nonisolated static func escapeCSV(_ value: String, separator: Character) -> String {
        guard value.contains(separator) || value.contains("\"") || value.contains("\n") else {
            return value
        }
        return "\"\(value.replacingOccurrences(of: "\"", with: "\"\""))\""
    }
}

enum ExportError: LocalizedError {
    case pdfUnavailable
    case csvEncodingFailed
    case fileWriteFailed

    var errorDescription: String? {
        switch self {
        case .pdfUnavailable: String(localized: "PDF-Export ist auf dieser Plattform nicht verfügbar.")
        case .csvEncodingFailed: String(localized: "Der CSV-Export konnte nicht kodiert werden.")
        case .fileWriteFailed: String(localized: "Die Exportdatei konnte nicht erstellt werden.")
        }
    }
}
