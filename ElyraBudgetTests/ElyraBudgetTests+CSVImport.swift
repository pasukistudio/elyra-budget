import Foundation
import Testing
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    private func importCSV(_ text: String) throws -> CSVImportResult {
        try TransactionImportService.parse(data: Data(text.utf8))
    }

    @Test func csvImportDetectsSeparatorFromHeaderNotFromContent() throws {
        // Komma-Datei, in der ein Semikolon nur im Titel vorkommt.
        let result = try importCSV("Datum,Titel,Betrag\n2026-01-05,\"Kaffee; Kuchen\",-4.50\n")
        #expect(result.rows.count == 1)
        #expect(result.rows[0].title == "Kaffee; Kuchen")
        #expect(result.rows[0].amount == Decimal(string: "4.5"))
    }

    @Test func csvImportReadsSemicolonFilesWithCommaDecimals() throws {
        let result = try importCSV("Datum;Titel;Betrag\n05.01.2026;Miete;-850,00\n")
        #expect(result.rows.count == 1)
        #expect(result.rows[0].amount == 850)
    }

    @Test func csvSeparatorDetectionFallsBackToMajorityOfFirstLines() {
        #expect(TransactionImportService.detectSeparator(in: "Datum\n1;2;3\n4;5;6\n") == ";")
        #expect(TransactionImportService.detectSeparator(in: "a\tb\tc\n") == "\t")
        #expect(TransactionImportService.detectSeparator(in: "nichts") == ",")
    }

    @Test func csvImportStripsByteOrderMark() throws {
        var data = Data([0xEF, 0xBB, 0xBF])
        data.append(Data("Datum;Titel;Betrag\n05.01.2026;Miete;-850\n".utf8))
        let result = try TransactionImportService.parse(data: data)
        #expect(result.rows.count == 1)
    }

    @Test func csvImportUsesSignWithoutTypeColumn() throws {
        let result = try importCSV("Datum;Titel;Betrag\n05.01.2026;Miete;-850\n06.01.2026;Gehalt;2000\n")
        #expect(result.rows[0].type == .expense)
        #expect(result.rows[0].amount == 850)
        #expect(result.rows[1].type == .income)
        #expect(result.rows[1].amount == 2000)
    }

    @Test func csvImportPrefersTypeColumnOverSign() throws {
        let result = try importCSV("Datum;Titel;Typ;Betrag\n05.01.2026;Gehalt;Einnahme;-2000\n06.01.2026;Kino;Ausgabe;12\n")
        #expect(result.rows[0].type == .income)
        #expect(result.rows[0].amount == 2000)
        #expect(result.rows[1].type == .expense)
    }

    @Test func csvImportCountsSkippedRows() throws {
        let result = try importCSV("Datum;Titel;Betrag\n05.01.2026;Miete;-850\nkaputt;;x\n07.01.2026;Kino;-12\n")
        #expect(result.rows.count == 2)
        #expect(result.skippedCount == 1)
    }
}
