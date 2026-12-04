import Foundation
import os

/// The text shown to a person when something went wrong. Errors of the system
/// and of the database are technical and in the language of the device; only
/// errors that bring their own German text are shown as they are.
enum UserFacingError {
    static func message(for error: Error, fallback: String) -> String {
        if let text = (error as? LocalizedError)?.errorDescription, !text.isEmpty {
            #if ACCOUNT
            return ServerMessage.german(text)
            #else
            return text
            #endif
        }
        AppLogger.persistence.error("Fehler ohne eigenen Text: \(String(describing: error))")
        return fallback
    }
}
