import Foundation

/// The texts of the delete confirmations. They name what goes along with the
/// deleted item, so nobody is surprised afterwards.
enum DeletionMessage {
    static func transaction(
        title: String,
        hasReceipt: Bool,
        hasLinkedContribution: Bool
    ) -> String {
        var text = "Die Buchung „\(title)“ wird dauerhaft gelöscht."
        if hasReceipt {
            text += " Der Beleg wird ebenfalls gelöscht."
        }
        if hasLinkedContribution {
            text += " Die zugehörige Einzahlung in ein Sparziel wird entfernt."
        }
        return text
    }

    static func budget(name: String) -> String {
        "Das Budget „\(name)“ wird dauerhaft gelöscht. Die Buchungen bleiben erhalten, ohne Budget."
    }

    static func fixedCost(title: String) -> String {
        "„\(title)“ wird dauerhaft gelöscht. Bereits gebuchte Termine bleiben in den Buchungen."
    }
}

extension Transaction {
    var deletionMessage: String {
        DeletionMessage.transaction(
            title: title,
            hasReceipt: receiptFilename != nil || receiptData != nil || receiptRecordName != nil,
            hasLinkedContribution: savingsContributionID != nil || roundUpSavingsContributionID != nil
        )
    }
}
