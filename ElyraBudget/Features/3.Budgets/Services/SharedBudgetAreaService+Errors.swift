import Foundation
import CloudKit
import SwiftData
import os

extension CloudKitSharedAreaService {
    /// Finds a `CKError` inside wrapped errors (Core Data / partial failures).
    nonisolated static func underlyingCloudKitError(in error: Error) -> CKError? {
        if let ckError = error as? CKError {
            if ckError.code == .partialFailure,
               let partial = ckError.partialErrorsByItemID?.values
                .compactMap({ $0 as? CKError })
                .first(where: { $0.code != .batchRequestFailed }) {
                return partial
            }
            return ckError
        }
        let nsError = error as NSError
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? Error {
            return underlyingCloudKitError(in: underlying)
        }
        return nil
    }

    /// Human readable message that names the real cause. For a full iCloud
    /// storage it distinguishes between the owner of a shared area (whose
    /// storage holds the shared data) and participants.
    static func userMessage(for error: Error, groupID: UUID?) -> String {
        if let sharedError = error as? SharedBudgetAreaError {
            return sharedError.localizedDescription
        }
        guard let ckError = underlyingCloudKitError(in: error) else {
            return error.localizedDescription
        }
        switch ckError.code {
        case .quotaExceeded:
            guard let groupID, isShared(groupID: groupID) else {
                return "Der iCloud-Speicher ist voll. Gib iCloud-Speicher frei oder erweitere deinen Speicherplan, damit die Synchronisierung wieder funktioniert."
            }
            if isSharedAreaOwner(groupID: groupID) {
                return "Dein iCloud-Speicher ist voll. Geteilte Bereiche belegen den Speicher der Person, die sie geteilt hat – das bist du. Gib iCloud-Speicher frei oder erweitere deinen Speicherplan."
            }
            return "Der iCloud-Speicher der Person, die diesen Bereich geteilt hat, ist voll. Geteilte Daten zählen zu deren Speicher. Bitte sie, iCloud-Speicher freizugeben – oder verschiebe den Bereich auf dein Konto (Bereiche verwalten ▸ ⋯ ▸ „Auf mein iCloud-Konto verschieben“)."
        case .notAuthenticated:
            return "Du bist nicht bei iCloud angemeldet. Melde dich in den iPhone-Einstellungen an und aktiviere iCloud für Elyra Budget."
        case .limitExceeded:
            return "Die Datenmenge ist für eine einzelne iCloud-Anfrage zu groß."
        case .networkUnavailable, .networkFailure:
            return "Keine Internetverbindung. Die Synchronisierung wird später erneut versucht."
        default:
            return ckError.localizedDescription
        }
    }

    static func isRetryableCloudKitError(_ error: CKError) -> Bool {
        switch error.code {
        case .networkUnavailable,
             .networkFailure,
             .serviceUnavailable,
             .requestRateLimited,
             .zoneBusy,
             .zoneNotFound:
            return true
        default:
            return false
        }
    }
}
