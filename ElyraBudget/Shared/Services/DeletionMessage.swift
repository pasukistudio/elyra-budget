import Foundation

/// The texts of the delete confirmations. They name what goes along with the
/// deleted item, so nobody is surprised afterwards.
enum DeletionMessage {
    static func transaction(
        title: String,
        hasReceipt: Bool,
        hasLinkedContribution: Bool
    ) -> String {
        var text = String(localized: "Die Buchung „\(title)“ wird dauerhaft gelöscht.")
        if hasReceipt {
            text += String(localized: " Der Beleg wird ebenfalls gelöscht.")
        }
        if hasLinkedContribution {
            text += String(localized: " Die zugehörige Einzahlung in ein Sparziel wird entfernt.")
        }
        return text
    }

    static func budget(name: String) -> String {
        String(localized: "Das Budget „\(name)“ wird dauerhaft gelöscht. Die Buchungen bleiben erhalten, ohne Budget.")
    }

    static func fixedCost(title: String) -> String {
        String(localized: "„\(title)“ wird dauerhaft gelöscht. Bereits gebuchte Termine bleiben in den Buchungen.")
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
