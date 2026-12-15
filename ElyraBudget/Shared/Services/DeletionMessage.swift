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

    /// Only offered for a budget nothing points to.
    static func budget(name: String) -> String {
        String(localized: "Das Budget „\(name)“ wurde nie benutzt: Es hat keine Buchungen, Fixkosten oder Sparziele. Es wird dauerhaft gelöscht, das lässt sich nicht rückgängig machen.")
    }

    /// A used budget is not removed from earlier months: it stays visible
    /// there with its bookings.
    static func deleteUsedBudget(name: String, hasBookingThisMonth: Bool) -> String {
        if hasBookingThisMonth {
            return String(localized: "„\(name)“ wird gelöscht. Es zählt noch bis zum Ende dieses Monats und fehlt ab dem nächsten Monat. In früheren Monaten bleibt es sichtbar und unverändert, seine Buchungen behalten es. Das Budget lässt sich nicht wiederherstellen. In geteilten Bereichen gilt das für alle Mitglieder.")
        }
        return String(localized: "„\(name)“ wird gelöscht und ist ab sofort weg, auch in diesem Monat. In früheren Monaten bleibt es sichtbar und unverändert, seine Buchungen behalten es. Das Budget lässt sich nicht wiederherstellen. In geteilten Bereichen gilt das für alle Mitglieder.")
    }

    /// Ending keeps the past as it was, so the text says what happens to the
    /// current and to earlier months.
    static func endBudget(name: String, hasBookingThisMonth: Bool) -> String {
        if hasBookingThisMonth {
            return String(localized: "„\(name)“ zählt noch bis zum Ende dieses Monats und fehlt ab dem nächsten Monat. Frühere Monate bleiben unverändert, auch ihre Buchungen, Limits und Auswertungen. Du findest das Budget unter „Archivierte Budgets“ und kannst es später wiederherstellen. In geteilten Bereichen gilt das für alle Mitglieder.")
        }
        return String(localized: "„\(name)“ ist ab sofort weg, auch in diesem Monat. Frühere Monate bleiben unverändert, auch ihre Buchungen, Limits und Auswertungen. Du findest das Budget unter „Archivierte Budgets“ und kannst es später wiederherstellen. In geteilten Bereichen gilt das für alle Mitglieder.")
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
