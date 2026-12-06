import Foundation

/// Wie Telefon und Uhr über WatchConnectivity sprechen. Nur Foundation,
/// damit beide Seiten dieselbe Datei nutzen.
enum WatchMessage {
    /// Schlüssel im Application Context (Telefon zur Uhr).
    static let snapshotKey = "snapshot"
    /// Nachricht der Uhr: „schick mir den aktuellen Stand".
    static let requestKey = "request"
    static let requestSnapshot = "snapshot"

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
