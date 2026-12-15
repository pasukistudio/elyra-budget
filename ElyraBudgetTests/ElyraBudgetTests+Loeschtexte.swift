import Foundation
import Testing
@testable import ElyraBudget

extension ElyraBudgetTests {
    @Test func deletionTextMentionsWhatGoesAlong() {
        let plain = DeletionMessage.transaction(title: "Kaffee", hasReceipt: false, hasLinkedContribution: false)
        #expect(plain == "Die Buchung „Kaffee“ wird dauerhaft gelöscht.")

        let full = DeletionMessage.transaction(title: "Kaffee", hasReceipt: true, hasLinkedContribution: true)
        #expect(full.contains("Beleg"))
        #expect(full.contains("Sparziel"))

        #expect(DeletionMessage.budget(name: "Essen").contains("nie benutzt"))
        let now = DeletionMessage.endBudget(name: "Essen", hasBookingThisMonth: false)
        #expect(now.contains("ab sofort") && now.contains("Frühere Monate bleiben unverändert"))
        let later = DeletionMessage.endBudget(name: "Essen", hasBookingThisMonth: true)
        #expect(later.contains("bis zum Ende dieses Monats") && later.contains("Frühere Monate bleiben unverändert"))
        #expect(DeletionMessage.fixedCost(title: "Miete").contains("gebuchte Termine bleiben"))
    }

    @Test func transactionDeletionTextReadsReceiptAndContributionFromTheTransaction() {
        let transaction = Transaction(title: "Beleg", amount: 5, type: .expense)
        #expect(!transaction.deletionMessage.contains("Beleg wird"))
        transaction.receiptFilename = "a.jpg"
        transaction.roundUpSavingsContributionID = UUID()
        #expect(transaction.deletionMessage.contains("Beleg wird"))
        #expect(transaction.deletionMessage.contains("Sparziel"))
    }
}
