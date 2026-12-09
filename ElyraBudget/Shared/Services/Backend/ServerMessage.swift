import Foundation

/// The server answers in English and with its own terms. This turns such an
/// answer into a German sentence; what is not recognised gets a general German
/// text instead of the English one.
enum ServerMessage {
    static var fallback: String { String(localized: "Das hat nicht geklappt. Bitte versuche es später noch einmal.") }

    private static var known: [(needles: [String], text: String)] { [
        (["row-level security", "permission denied", "not authorized", "forbidden"],
         String(localized: "Dafür fehlt die Berechtigung.")),
        (["sharing paused"],
         String(localized: "Das Teilen dieses Bereichs pausiert gerade.")),
        (["could not find the function"],
         String(localized: "Das kann der Server noch nicht.")),
        (["invitation invalid or expired"],
         String(localized: "Der Code stimmt nicht oder ist abgelaufen. Lass dir einen neuen geben.")),
        (["token has expired or is invalid", "otp_expired", "invalid otp", "invalid login credentials"],
         String(localized: "Der Code stimmt nicht oder ist abgelaufen. Fordere einen neuen an.")),
        (["rate limit", "too many requests", "over_email_send_rate_limit", "over_request_rate_limit"],
         String(localized: "Zu viele Versuche. Bitte warte einen Moment und versuche es dann erneut.")),
        (["jwt expired", "invalid jwt", "session missing", "session_not_found", "refresh token"],
         String(localized: "Du bist nicht mehr angemeldet. Melde dich bitte erneut an.")),
        (["duplicate key", "already exists"],
         String(localized: "Diesen Eintrag gibt es schon.")),
        (["payload too large", "exceeded the maximum allowed size", "entity too large"],
         String(localized: "Die Datei ist zu groß.")),
        (["email address is invalid", "unable to validate email address"],
         String(localized: "Die E-Mail-Adresse ist ungültig.")),
        (["signups not allowed", "user not found"],
         String(localized: "Zu dieser Anmeldung gibt es kein Konto.")),
        (["service unavailable", "bad gateway", "gateway timeout", "internal server error"],
         String(localized: "Der Server ist gerade nicht erreichbar. Bitte versuche es später noch einmal."))
    ] }

    /// Words that only an English sentence has.
    private static let englishWords: Set<String> = [
        "the", "is", "are", "not", "was", "failed", "invalid", "error", "request", "could", "unable",
        "must", "expired", "found", "already", "violates", "cannot", "exceeded", "missing",
        "unauthorized", "denied", "too", "with", "for", "this", "that", "has", "have"
    ]

    static func german(_ error: Error) -> String {
        german(error.localizedDescription)
    }

    static func german(_ message: String) -> String {
        let lowered = message.lowercased()
        if let match = known.first(where: { $0.needles.contains { lowered.contains($0) } }) {
            return match.text
        }
        // An English app shows English texts as they are.
        if Bundle.main.preferredLocalizations.first?.hasPrefix("en") == true { return message }
        return looksEnglish(lowered) ? fallback : message
    }

    /// Texts of the system are already in the language of the device. Only
    /// what clearly is English, and has no German umlaut, is replaced.
    static func looksEnglish(_ lowered: String) -> Bool {
        guard !lowered.contains(where: { "äöüß".contains($0) }) else { return false }
        let words = lowered.split { !$0.isLetter && $0 != "_" }.map(String.init)
        return words.contains { englishWords.contains($0) }
    }
}
