import Foundation

enum SharedBudgetAreaError: LocalizedError {
    case unsupportedPayload
    case invalidShareRecord
    case payloadTooLarge(Int)
    case receiptHydrationIncomplete
    case conflictRetryLimitExceeded

    var errorDescription: String? {
        switch self {
        case .unsupportedPayload:
            return "Die geteilten Bereichsdaten konnten nicht gelesen werden."
        case .invalidShareRecord:
            return "Der geteilte Budgetbereich ist nicht gültig und konnte nicht geöffnet werden."
        case .payloadTooLarge:
            return "Der geteilte Budgetbereich ist zu groß für die iCloud-Synchronisierung. Bitte reduziere den Umfang oder teile die Daten auf mehrere Bereiche auf."
        case .receiptHydrationIncomplete:
            return "Ein Beleg konnte noch nicht vollständig aus iCloud geladen werden. Die Synchronisierung wird erneut versucht."
        case .conflictRetryLimitExceeded:
            return "Die iCloud-Synchronisierung konnte wegen wiederholter Änderungen auf einem anderen Gerät noch nicht abgeschlossen werden."
        }
    }
}
