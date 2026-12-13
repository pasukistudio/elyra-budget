import Foundation

/// Eine Ausgabe, die auf der Uhr erfasst wurde. Die UUID entsteht auf der
/// Uhr; so kann das Telefon eine zweimal gesendete Buchung erkennen.
nonisolated struct WatchExpenseRequest: Codable, Equatable, Identifiable {
    var id: UUID
    /// Immer positiv, das Telefon legt eine Ausgabe an.
    var amount: Decimal
    var budgetID: UUID?
    var areaID: UUID?
    var title: String
    var createdAt: Date

    enum CodingKeys: String, CodingKey {
        case id, amount, budgetID, areaID, title, createdAt
    }

    init(
        id: UUID = UUID(), amount: Decimal, budgetID: UUID? = nil,
        areaID: UUID? = nil, title: String = "", createdAt: Date = Date()
    ) {
        self.id = id
        self.amount = amount
        self.budgetID = budgetID
        self.areaID = areaID
        self.title = title
        self.createdAt = createdAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        amount = try c.decodeDecimal(.amount)
        budgetID = try c.decodeIfPresent(UUID.self, forKey: .budgetID)
        areaID = try c.decodeIfPresent(UUID.self, forKey: .areaID)
        title = try c.decode(String.self, forKey: .title)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeDecimal(amount, forKey: .amount)
        try c.encodeIfPresent(budgetID, forKey: .budgetID)
        try c.encodeIfPresent(areaID, forKey: .areaID)
        try c.encode(title, forKey: .title)
        try c.encode(createdAt, forKey: .createdAt)
    }

    /// Ein Betrag über null und in vernünftiger Größe. Alles andere lehnt
    /// das Telefon ab.
    var isValid: Bool {
        amount > 0 && amount < 1_000_000_000
    }
}

/// Antwort des Telefons auf eine Buchung.
nonisolated struct WatchExpenseReply: Codable, Equatable {
    enum Outcome: String, Codable {
        /// Neu gebucht.
        case booked
        /// Diese UUID war schon gebucht; nichts doppelt angelegt.
        case duplicate
        /// Betrag ungültig oder Budget/Bereich unbekannt.
        case rejected
    }

    var id: UUID
    var outcome: Outcome
}

/// Warteschlange der Uhr: Ausgaben, die noch nicht ans Telefon gingen oder
/// noch keine Antwort haben. Reiner Wert, damit sie sich ohne Gerät testen
/// lässt; die Uhr speichert ihn als JSON.
struct WatchExpenseQueue: Codable, Equatable {
    struct Entry: Codable, Equatable, Identifiable {
        var request: WatchExpenseRequest
        /// Wann die Ausgabe an das Telefon übergeben wurde (`nil`: noch nicht).
        var sentAt: Date?
        /// Für Anzeige und Hinweise auf der Uhr.
        var budgetName: String?
        var currencyCode: String?
        var id: UUID { request.id }
    }

    /// Wie lange „Rückgängig" auf der Uhr möglich ist.
    static let undoWindow: TimeInterval = 10

    private(set) var entries: [Entry] = []
    /// Vom Telefon abgelehnt und noch nicht weggetippt. Optional, damit
    /// gespeicherte Warteschlangen älterer Versionen lesbar bleiben.
    private var rejected: [Entry]?

    var rejectedEntries: [Entry] { rejected ?? [] }

    var isEmpty: Bool { entries.isEmpty }

    /// Alles, was das Telefon noch nicht bestätigt hat, in der Reihenfolge der Erfassung.
    var pending: [WatchExpenseRequest] { entries.map(\.request) }

    /// Noch nicht an `transferUserInfo` übergeben.
    var unsent: [WatchExpenseRequest] {
        entries.filter { $0.sentAt == nil }.map(\.request)
    }

    mutating func enqueue(
        _ request: WatchExpenseRequest, budgetName: String? = nil, currencyCode: String? = nil
    ) {
        guard request.isValid, !entries.contains(where: { $0.id == request.id }) else { return }
        entries.append(Entry(request: request, budgetName: budgetName, currencyCode: currencyCode))
    }

    /// Nicht übergeben und älter als das Rückgängig-Fenster: jetzt senden.
    func dueForSending(now: Date) -> [WatchExpenseRequest] {
        entries
            .filter { $0.sentAt == nil && now.timeIntervalSince($0.request.createdAt) >= Self.undoWindow }
            .map(\.request)
    }

    /// Übergeben, aber seit `age` Sekunden ohne Antwort: noch einmal senden.
    /// Das Telefon erkennt die UUID und bucht nichts doppelt.
    func awaitingReply(olderThan age: TimeInterval, now: Date) -> [WatchExpenseRequest] {
        entries
            .filter { entry in
                guard let sentAt = entry.sentAt else { return false }
                return now.timeIntervalSince(sentAt) >= age
            }
            .map(\.request)
    }

    mutating func markSent(_ id: UUID, at date: Date) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].sentAt = date
    }

    /// Entfernt die Ausgabe nur, solange sie noch nicht übergeben wurde und
    /// das Rückgängig-Fenster offen ist. Danach muss man am Telefon löschen.
    @discardableResult
    mutating func undo(_ id: UUID, now: Date) -> Bool {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return false }
        let entry = entries[index]
        guard entry.sentAt == nil,
              now.timeIntervalSince(entry.request.createdAt) <= Self.undoWindow
        else { return false }
        entries.remove(at: index)
        return true
    }

    /// Antwort des Telefons: bei jedem Ergebnis ist die Ausgabe erledigt.
    @discardableResult
    mutating func apply(_ reply: WatchExpenseReply) -> Bool {
        guard let index = entries.firstIndex(where: { $0.id == reply.id }) else { return false }
        let entry = entries.remove(at: index)
        if reply.outcome == .rejected {
            rejected = Array((rejectedEntries + [entry]).suffix(5))
        }
        return true
    }

    /// Der neue Stand enthält diese Ausgaben schon: sie sind erledigt, auch
    /// wenn die Antwort noch unterwegs ist.
    @discardableResult
    mutating func confirm(_ ids: [UUID]) -> Bool {
        let before = entries.count
        entries.removeAll { ids.contains($0.id) }
        return entries.count != before
    }

    mutating func dismissRejected(_ id: UUID) {
        rejected?.removeAll { $0.id == id }
    }

    func jsonData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }

    static func decode(from data: Data) throws -> WatchExpenseQueue {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(WatchExpenseQueue.self, from: data)
    }
}
