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

    @Test func csvImportReadsWindowsLineEndings() throws {
        let result = try importCSV("Datum;Titel;Betrag\r\n05.01.2026;Miete;-850,00\r\n06.01.2026;Gehalt;2000,00\r\n")
        #expect(result.rows.count == 2)
        #expect(result.skippedCount == 0)
        #expect(result.rows[0].title == "Miete")
        #expect(result.rows[1].amount == 2000)
    }

    @Test func csvImportReadsMixedAndOldMacLineEndings() throws {
        let mixed = try importCSV("Datum;Titel;Betrag\r\n05.01.2026;Miete;-850\n06.01.2026;Gehalt;2000\r\n07.01.2026;Kino;-12")
        #expect(mixed.rows.map(\.title) == ["Miete", "Gehalt", "Kino"])
        let oldMac = try importCSV("Datum;Titel;Betrag\r05.01.2026;Miete;-850\r06.01.2026;Gehalt;2000\r")
        #expect(oldMac.rows.map(\.title) == ["Miete", "Gehalt"])
    }

    @Test func csvImportKeepsLineBreakInsideQuotedFieldWithWindowsLineEndings() throws {
        let result = try importCSV("Datum;Titel;Betrag;Notiz\r\n05.01.2026;Miete;-850;\"Zeile 1\r\nZeile 2\"\r\n06.01.2026;Kino;-12;\r\n")
        #expect(result.rows.count == 2)
        #expect(result.rows[0].note == "Zeile 1\nZeile 2")
        #expect(result.rows[1].title == "Kino")
    }

    @Test func csvSeparatorDetectionWorksWithWindowsLineEndings() {
        #expect(TransactionImportService.detectSeparator(in: "Datum\r\n1;2;3\r\n4;5;6\r\n") == ";")
        #expect(TransactionImportService.detectSeparator(in: "Datum,Titel\r\n1;2;3\r\n") == ",")
    }
}

@MainActor
extension ElyraBudgetTests {
    /// 12" Pizza, written without quotes: the single quote used to open a
    /// quoted field that swallowed every row after it.
    @Test func csvImportKeepsRowsAfterALoneQuote() throws {
        let text = "Datum;Titel;Betrag\n05.01.2026;12\" Pizza;-9\n06.01.2026;\"Offen;-5\n07.01.2026;\"Zoll\" Adapter;-7\n08.01.2026;Kino;-12\n"
        let result = try TransactionImportService.parse(data: Data(text.utf8))
        #expect(result.rows.map(\.title) == ["12\" Pizza", "\"Offen", "\"Zoll\" Adapter", "Kino"])
        #expect(result.skippedCount == 0)
    }

    @Test func csvImportStillReadsQuotedFields() throws {
        let text = "Datum,Titel,Betrag,Notiz\n05.01.2026, \"Kaffee, \"\"groß\"\"\" ,-9,\"\"\n06.01.2026,\"\"\"\",-5,\"a\nb\"\n"
        let result = try TransactionImportService.parse(data: Data(text.utf8))
        #expect(result.rows.map(\.title) == ["Kaffee, \"groß\"", "\""])
        #expect(result.rows.map(\.note) == ["", "a\nb"])
    }

    @Test func csvImportPrefersTheActiveAreaOfAName() throws {
        let archived = BudgetGroup(name: "Haushalt")
        archived.isArchived = true
        let active = BudgetGroup(name: "Haushalt")
        let open = BudgetGroup(name: "Privat")
        func target(_ name: String?, _ groups: [BudgetGroup]) -> BudgetGroup? {
            TransactionImportService.targetGroup(named: name, in: groups, fallback: open)
        }

        #expect(target("haushalt", [archived, active, open]) === active)
        #expect(target("Haushalt", [archived, open]) === archived)
        #expect(target("Urlaub", [active, open]) === open)
        #expect(target(nil, [active, open]) === open)
    }
}
