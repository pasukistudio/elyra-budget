import Foundation
import PDFKit
import SwiftData
import Testing
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    /// The PDF must be complete when it is returned: with all pages and the
    /// end of file marker. It was once only the header (53 bytes).
    @Test func exportedPDFIsCompleteAndHasContent() throws {
        let container = try ModelContainer(
            for: Schema([
                UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
                Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
                SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self
            ]),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
        let transactions = (1...60).map {
            Transaction(title: "Buchung \($0)", amount: Decimal($0) + Decimal(string: "0.5")!, type: .expense)
        }
        transactions.forEach(container.mainContext.insert)

        let url = try TransactionExportService.write(
            transactions: transactions, month: .now, currencyCode: "EUR", format: .pdf
        )
        let data = try Data(contentsOf: url)

        #expect(data.count > 1_500)
        #expect(String(decoding: data.prefix(5), as: UTF8.self) == "%PDF-")
        #expect(String(decoding: data.suffix(16), as: UTF8.self).contains("%%EOF"))
        // 60 lines do not fit on one page: more than one page object.
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.components(separatedBy: "/Type /Page\n").count - 1 >= 2
            || text.components(separatedBy: "/Type /Page").count - 1 >= 3)
    }

    /// The report heading and every booking must be on an A4 page. Text above
    /// the page edge is in the file but neither shown nor printed.
    @Test func exportedPDFKeepsHeadingAndEveryBookingOnThePage() throws {
        let container = try ModelContainer(
            for: Schema([
                UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
                Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
                SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self
            ]),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
        let titles = (1...120).map { String(format: "Posten-%03d", $0) }
        let transactions = titles.map {
            Transaction(title: $0, amount: Decimal(string: "12.5")!, type: .expense)
        }
        transactions.forEach(container.mainContext.insert)

        let url = try TransactionExportService.write(
            transactions: transactions, month: .now, currencyCode: "EUR", format: .pdf
        )
        let document = try #require(PDFDocument(url: url))
        #expect(document.pageCount >= 3)
        for index in 0..<document.pageCount {
            let size = try #require(document.page(at: index)).bounds(for: .mediaBox).size
            #expect(size == CGSize(width: 595, height: 842))
        }

        for text in [String(localized: "Elyra Budget – Buchungen")] + titles {
            let matches = document.findString(text, withOptions: [])
            #expect(matches.count == 1, "\(text) fehlt")
            for match in matches {
                let page = try #require(match.pages.first)
                #expect(page.bounds(for: .mediaBox).contains(match.bounds(for: page)), "\(text) liegt außerhalb der Seite")
            }
        }
    }

    @Test func exportedPDFOfNoTransactionsIsStillAValidFile() throws {
        let url = try TransactionExportService.write(
            transactions: [], month: .now, currencyCode: "EUR", format: .pdf
        )
        let data = try Data(contentsOf: url)

        #expect(data.count > 500)
        #expect(String(decoding: data.suffix(16), as: UTF8.self).contains("%%EOF"))
    }
}
