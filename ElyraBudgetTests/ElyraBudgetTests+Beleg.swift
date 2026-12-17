import Foundation
import SwiftData
import Testing
import UIKit
@testable import ElyraBudget

/// Invented receipts only.
private let supermarket = [
    "GLOBUS", "Musterstraße 1", "12345 Musterstadt", "EUR",
    "Vollmilch 1,19", "Bananen 1,234 kg x 1,69 EUR/kg 2,09", "Pfand 0,25", "Kaffee 6,99",
    "Zwischensumme 10,52", "Rabatt -0,50",
    "SUMME EUR 10,02",
    "Bar 20,00", "Rückgeld 9,98",
    "MwSt 7% Netto 9,36 Steuer 0,66 Brutto 10,02",
    "Datum: 12.12.2026 18:03 Uhr", "Coupon gültig bis 31.12.2026"
]

private let receiptNow = Date(timeIntervalSince1970: 1_797_422_400) // 16.12.2026

private func decimal(_ text: String) -> Decimal? {
    Decimal(string: text, locale: Locale(identifier: "en_US_POSIX"))
}

@MainActor
extension ElyraBudgetTests {
    @Test func receiptReadsSumDateAndMerchant() throws {
        let facts = ReceiptParser.parse(supermarket, now: receiptNow)
        #expect(facts.total == decimal("10.02"))
        #expect(facts.currency == "EUR")
        #expect(facts.merchant == "Globus")
        let day = Calendar.current.dateComponents([.year, .month, .day], from: try #require(facts.date))
        #expect([day.year, day.month, day.day] == [2026, 12, 12])
    }

    @Test(arguments: [
        (["Summe 23,45", "zu zahlen 21,45"], "21.45"),
        (["Gesamtbetrag: 1.234,56 €"], "1234.56"),
        (["Total $1,234.56"], "1234.56"),
        (["SUMME", "15,80 €"], "15.80"),
        (["Gegeben Summe 50,00", "Gesamt 12,30", "Rückgeld 37,70"], "12.30"),
        (["Girocard", "Betrag EUR 8,40"], "8.40"),
        (["Betrag EUR 30,00", "Summe 10,00"], "10.00"),
        (["Summe 3 Artikel 7,77"], "7.77"),
        (["Summe 19% 4,99"], "4.99"),
        (["COLGATE TOTAL 2,95", "SUMME 8,40"], "8.40"),
        (["Pfand gesamt 3,30", "Summe 18,30"], "18.30"),
        (["Gesamtersparnis 2,00", "Gesamt Mehrwertsteuer 1,10", "Summe 9,00"], "9.00"),
        (["Gesamtbetrag inkl. 19% MwSt. 23,80"], "23.80"),
        (["Total CHF 1'234.56"], "1234.56")
    ])
    func receiptTotal(lines: [String], total: String) {
        #expect(ReceiptParser.total(in: lines) == decimal(total))
    }

    @Test(arguments: [
        ["Milch 1,19", "Bar 20,00", "Rückgeld 18,81"],
        ["Summe MwSt 1,23", "Gegeben 10,00"],
        ["Summe 12.12.2026"],
        ["Summe -4,00"],
        []
    ])
    func receiptWithoutClearTotalStaysEmpty(lines: [String]) {
        #expect(ReceiptParser.total(in: lines) == nil)
    }

    @Test func receiptKeepsUnreadValuesEmpty() {
        let facts = ReceiptParser.parse(["12345", "4,99", "gültig bis 01.01.2026"], now: receiptNow)
        #expect(facts == ReceiptFacts())
    }

    @Test func receiptPiecesAtOneHeightBecomeALine() {
        let rows = ReceiptRecognizer.rows([
            ("10,02", CGRect(x: 0.7, y: 0.501, width: 0.2, height: 0.02)),
            ("Kopf", CGRect(x: 0.1, y: 0.9, width: 0.2, height: 0.02)),
            ("SUMME", CGRect(x: 0.1, y: 0.5, width: 0.2, height: 0.02))
        ])
        #expect(rows == ["Kopf", "SUMME 10,02"])
    }

    @Test func swissReceiptWithEuroTotalIsInFrancs() {
        #expect(ReceiptParser.parse(["Total CHF 23.45", "EUR 24.10"]).currency == "CHF")
    }

    /// A photo held upright is stored lying, with a note which way is up.
    @Test func receiptPhotoIsReadTheRightWayUp() async throws {
        let bounds = CGRect(x: 0, y: 0, width: 600, height: 800)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let upright = UIGraphicsImageRenderer(bounds: bounds, format: format).image { context in
            UIColor.white.setFill()
            context.fill(bounds)
            ("SUMME 10,02" as NSString).draw(
                at: CGPoint(x: 40, y: 300),
                withAttributes: [.font: UIFont.monospacedSystemFont(ofSize: 40, weight: .regular)]
            )
        }
        let lying = UIGraphicsImageRenderer(size: CGSize(width: 800, height: 600), format: format).image { context in
            context.cgContext.translateBy(x: 0, y: 600)
            context.cgContext.rotate(by: -.pi / 2)
            upright.draw(at: .zero)
        }
        let turned = UIImage(cgImage: try #require(lying.cgImage), scale: 1, orientation: .right)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).jpg")
        try #require(turned.jpegData(compressionQuality: 0.9)).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let facts = await ReceiptRecognizer.facts(of: url)
        #expect(facts.total == decimal("10.02"))
    }

    @Test(arguments: ["pdf", "png"])
    func receiptIsReadFromFile(kind: String) async throws {
        let bounds = CGRect(x: 0, y: 0, width: 600, height: 800)
        let draw = {
            let font = UIFont.monospacedSystemFont(ofSize: 24, weight: .regular)
            for (row, line) in supermarket.enumerated() {
                (line as NSString).draw(at: CGPoint(x: 20, y: 20 + row * 44), withAttributes: [.font: font])
            }
        }
        let data = kind == "pdf"
            ? UIGraphicsPDFRenderer(bounds: bounds).pdfData { context in
                context.beginPage()
                draw()
            }
            : UIGraphicsImageRenderer(bounds: bounds).pngData { context in
                UIColor.white.setFill()
                context.fill(bounds)
                draw()
            }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).\(kind)")
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let facts = await ReceiptRecognizer.facts(of: url)
        #expect(facts.total == decimal("10.02"))
        #expect(facts.merchant == "Globus")
        #expect(facts.date != nil)
    }

    @Test func sharedReceiptPrefill() {
        let file = URL(fileURLWithPath: "/tmp/beleg.pdf")
        let empty = PaymentPrefill(receipt: file, facts: ReceiptFacts())
        #expect(empty.title.isEmpty)
        #expect(empty.amount(for: "EUR") == nil)
        #expect(empty.amountNotice(for: "EUR") != nil)
        #expect(!empty.dateRecognized)

        let read = PaymentPrefill(
            receipt: file,
            facts: ReceiptFacts(merchant: "Globus", total: decimal("10.02"), currency: "EUR", date: receiptNow)
        )
        #expect(read.amount(for: "EUR") == decimal("10.02"))
        #expect(read.amountNotice(for: "EUR") == nil)
        #expect(read.amount(for: "CHF") == nil)
        #expect(read.date == receiptNow)
    }

    @Test func inboxKeepsReceiptsUntilRemoved() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Inbox-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let inbox = SharedReceiptInbox(directory: directory)
        #expect(inbox.files().isEmpty)
        try inbox.add(Data([1]), filename: "Bon.pdf")
        try inbox.add(Data([2]), filename: "Bon.pdf")
        let files = inbox.files()
        #expect(files.map(\.lastPathComponent) == ["Bon.pdf", "Bon.pdf"])
        inbox.remove(try #require(files.first))
        #expect(inbox.files().count == 1)
        // Only files of the inbox.
        inbox.remove(directory.appendingPathComponent("x"))
        #expect(inbox.files().count == 1)
    }

    @Test func inboxFilenames() {
        #expect(SharedReceiptInbox.filename(suggested: nil, fileExtension: "jpg") == "Beleg.jpg")
        #expect(SharedReceiptInbox.filename(suggested: "../Bon.PDF", fileExtension: "pdf") == "-Bon.pdf")
        #expect(SharedReceiptInbox.filename(suggested: String(repeating: "ä", count: 300), fileExtension: "pdf").utf8.count <= 84)
    }

    @Test func matchingBookingsAreNearInTimeAndOfThatAmount() throws {
        let container = try ModelContainer(
            for: Schema([Transaction.self, Budget.self, BudgetGroup.self, SavingsGoal.self,
                         SavingsContribution.self, FixedCost.self]),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)]
        )
        let context = container.mainContext
        let group = BudgetGroup(name: "Privat")
        context.insert(group)
        let calendar = Calendar.current
        func add(_ title: String, _ amount: String, days: Int, type: TransactionType = .expense) {
            context.insert(Transaction(
                title: title,
                amount: decimal(amount)!,
                date: calendar.date(byAdding: .day, value: days, to: receiptNow)!,
                note: "",
                type: type,
                budget: nil,
                group: group
            ))
        }
        add("zwei Tage", "10.02", days: -2)
        add("selber Tag", "10.02", days: 0)
        add("zu alt", "10.02", days: -4)
        add("anderer Betrag", "10.03", days: 0)
        add("Einnahme", "10.02", days: 0, type: .income)
        let all = try context.fetch(FetchDescriptor<Transaction>())
        let found = MatchingBookings.find(
            amount: decimal("10.02")!, date: receiptNow, currencyCode: "EUR", in: all
        )
        #expect(found.map(\.title) == ["selber Tag", "zwei Tage"])
        #expect(MatchingBookings.find(
            amount: decimal("10.02")!, date: receiptNow, currencyCode: "CHF", in: all
        ).isEmpty)

        // Rounded up to 11: the receipt still names what was paid.
        add("gerundet", "11", days: 1)
        let rounded = try #require(context.fetch(FetchDescriptor<Transaction>()).first { $0.title == "gerundet" })
        rounded.roundUpOriginalAmount = decimal("10.02")
        group.roundUpTransactionsEnabled = true
        #expect(MatchingBookings.find(
            amount: decimal("10.02")!, date: receiptNow, currencyCode: "EUR",
            in: try context.fetch(FetchDescriptor<Transaction>())
        ).map(\.title).contains("gerundet"))

        let target = try #require(found.first)
        try SwiftDataTransactionRepository(modelContext: context)
            .attachReceipt("x-Beleg.jpg", data: Data([1]), to: target)
        #expect(target.amount == decimal("10.02"))
        #expect(target.receiptFilename == "x-Beleg.jpg")
        #expect(target.title == "selber Tag")
        #expect(try context.fetchCount(FetchDescriptor<Transaction>()) == 6)
    }
}
