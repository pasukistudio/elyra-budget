import Foundation

/// The one JSON setup of everything the phone, the watch and the complication
/// exchange or store: dates as ISO 8601.
nonisolated enum WatchJSON {
    static func encoder(sortedKeys: Bool = false) -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if sortedKeys { encoder.outputFormatting = [.sortedKeys] }
        return encoder
    }

    static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

/// Wie Telefon und Uhr über WatchConnectivity sprechen. Nur Foundation,
/// damit beide Seiten dieselbe Datei nutzen.
nonisolated enum WatchMessage {
    /// Schlüssel im Application Context (Telefon zur Uhr).
    static let snapshotKey = "snapshot"
    /// Nachricht der Uhr: „schick mir den aktuellen Stand".
    static let requestKey = "request"
    static let requestSnapshot = "snapshot"

    /// Schlüssel im User Info (Uhr zum Telefon und zurück).
    static let expenseKey = "expense"
    static let replyKey = "reply"

    static func userInfo(for request: WatchExpenseRequest) throws -> [String: Any] {
        [expenseKey: try WatchJSON.encoder().encode(request)]
    }

    static func userInfo(for reply: WatchExpenseReply) throws -> [String: Any] {
        [replyKey: try WatchJSON.encoder().encode(reply)]
    }

    static func expense(from userInfo: [String: Any]) -> WatchExpenseRequest? {
        guard let data = userInfo[expenseKey] as? Data else { return nil }
        return try? WatchJSON.decoder.decode(WatchExpenseRequest.self, from: data)
    }

    static func reply(from userInfo: [String: Any]) -> WatchExpenseReply? {
        guard let data = userInfo[replyKey] as? Data else { return nil }
        return try? WatchJSON.decoder.decode(WatchExpenseReply.self, from: data)
    }

    enum DecodingFailure: Error, Equatable {
        /// Der Schnappschuss ist neuer als diese Uhr-App versteht.
        case unsupportedVersion(Int)
    }

    static func context(for snapshot: WatchSnapshot) throws -> [String: Any] {
        [snapshotKey: try snapshot.jsonData()]
    }

    /// `nil`, wenn der Context keinen Schnappschuss enthält.
    static func snapshot(from context: [String: Any]) throws -> WatchSnapshot? {
        guard let data = context[snapshotKey] as? Data else { return nil }
        return try snapshot(fromData: data)
    }

    static func snapshot(fromData data: Data) throws -> WatchSnapshot {
        let snapshot = try WatchSnapshot.decode(from: data)
        guard snapshot.version <= WatchSnapshot.currentVersion else {
            throw DecodingFailure.unsupportedVersion(snapshot.version)
        }
        return snapshot
    }
}
