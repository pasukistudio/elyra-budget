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
        /// Gerade nicht speicherbar: die Uhr behält die Ausgabe und sendet
        /// sie wieder. Eine ältere Uhr-App versteht die Antwort nicht und
        /// wartet damit ebenso.
        case later
    }

    var id: UUID
    var outcome: Outcome
}

/// Warteschlange der Uhr: Ausgaben, die noch nicht ans Telefon gingen oder
/// noch keine Antwort haben, dazu die gebuchten, deren Stand noch fehlt.
/// Reiner Wert, damit sie sich ohne Gerät testen lässt; die Uhr speichert ihn
/// als JSON. Neue Felder sind optional, damit gespeicherte Warteschlangen
/// älterer Versionen lesbar bleiben.
struct WatchExpenseQueue: Codable, Equatable {
    struct Entry: Codable, Equatable, Identifiable {
        var request: WatchExpenseRequest
        /// Wann die Ausgabe zuletzt ans Telefon übergeben wurde (`nil`: noch nicht).
        var sentAt: Date?
        /// Für Anzeige und Hinweise auf der Uhr.
        var budgetName: String?
        var currencyCode: String?
        /// Wann die erste Übergabe war; ab da zählt die Zeit ohne Antwort.
        var firstSentAt: Date?
        /// Wie oft übergeben wurde; bestimmt den Abstand zum nächsten Versuch.
        var attempts: Int?
        /// Wann das Telefon „gebucht“ geantwortet hat.
        var answeredAt: Date?
        var id: UUID { request.id }

        /// Seit Tagen ohne Antwort: wird nicht mehr von selbst gesendet.
        func isUndelivered(now: Date) -> Bool {
            sentAt != nil
                && now.timeIntervalSince(firstSentAt ?? request.createdAt) >= WatchExpenseQueue.undeliveredAfter
        }
    }

    /// Wie lange „Rückgängig" auf der Uhr angeboten wird.
    static let undoWindow: TimeInterval = 10
    /// Ein Tipp ganz am Ende des Fensters zählt noch; gesendet wird erst danach.
    static let undoGrace: TimeInterval = 1
    /// Abstände zwischen den Versuchen; der letzte gilt für alle weiteren.
    static let retryDelays: [TimeInterval] = [300, 1800, 7200, 43_200]
    /// So lange ohne Antwort gilt eine Ausgabe als nicht zugestellt.
    static let undeliveredAfter: TimeInterval = 3 * 86_400

    private(set) var entries: [Entry] = []
    /// Vom Telefon abgelehnt und noch nicht weggetippt.
    private var rejected: [Entry]?
    /// Gebucht, aber noch in keinem Stand des Telefons: bleibt abgezogen,
    /// wird aber nie mehr gesendet.
    private var confirmed: [Entry]?

    var rejectedEntries: [Entry] { rejected ?? [] }
    var confirmedEntries: [Entry] { confirmed ?? [] }

    /// Nichts mehr unterwegs.
    var isEmpty: Bool { entries.isEmpty }

    /// Alles, was noch nicht in den Zahlen des Telefons steckt.
    var pending: [WatchExpenseRequest] { (confirmedEntries + entries).map(\.request) }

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

    /// Nicht übergeben und das Rückgängig-Fenster ist vorbei: jetzt senden.
    func dueForSending(now: Date) -> [WatchExpenseRequest] {
        entries
            .filter {
                $0.sentAt == nil
                    && now.timeIntervalSince($0.request.createdAt) >= Self.undoWindow + Self.undoGrace
            }
            .map(\.request)
    }

    /// Übergeben, ohne Antwort und der Abstand zum letzten Versuch ist um:
    /// noch einmal senden. Das Telefon erkennt die UUID und bucht nichts doppelt.
    func dueForRetry(now: Date) -> [WatchExpenseRequest] {
        entries
            .filter { entry in
                guard let sentAt = entry.sentAt, !entry.isUndelivered(now: now) else { return false }
                let index = min(max((entry.attempts ?? 1) - 1, 0), Self.retryDelays.count - 1)
                return now.timeIntervalSince(sentAt) >= Self.retryDelays[index]
            }
            .map(\.request)
    }

    func undelivered(now: Date) -> [Entry] {
        entries.filter { $0.isUndelivered(now: now) }
    }

    mutating func markSent(_ id: UUID, at date: Date) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        var entry = entries[index]
        // Warteschlangen der Vorversion haben nur `sentAt`.
        entry.attempts = (entry.attempts ?? (entry.sentAt == nil ? 0 : 1)) + 1
        if entry.sentAt == nil, entry.firstSentAt == nil { entry.firstSentAt = date }
        entry.sentAt = date
        entries[index] = entry
    }

    /// „Erneut senden“: beginnt mit derselben UUID von vorn.
    mutating func retry(_ id: UUID, now: Date) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].sentAt = nil
        entries[index].attempts = nil
        entries[index].firstSentAt = now
    }

    /// „Verwerfen“: die Ausgabe ist weg und nicht mehr abgezogen.
    mutating func discard(_ id: UUID) {
        entries.removeAll { $0.id == id }
    }

    /// Ob „Rückgängig“ noch geht: nicht übergeben und das Fenster offen.
    func canUndo(_ id: UUID, now: Date) -> Bool {
        guard let entry = entries.first(where: { $0.id == id }) else { return false }
        return entry.sentAt == nil
            && now.timeIntervalSince(entry.request.createdAt) < Self.undoWindow + Self.undoGrace
    }

    /// Schon ans Telefon übergeben (oder von ihm beantwortet).
    func isHandedOver(_ id: UUID) -> Bool {
        !entries.contains { $0.id == id && $0.sentAt == nil }
    }

    /// Entfernt die Ausgabe nur, solange `canUndo` gilt. Danach muss man am
    /// Telefon löschen.
    @discardableResult
    mutating func undo(_ id: UUID, now: Date) -> Bool {
        guard canUndo(id, now: now) else { return false }
        entries.removeAll { $0.id == id }
        return true
    }

    /// Antwort des Telefons: außer bei „später“ wird nicht mehr gesendet.
    /// Gebuchtes bleibt abgezogen, bis ein Stand es enthält.
    @discardableResult
    mutating func apply(_ reply: WatchExpenseReply, at date: Date = Date()) -> Bool {
        guard reply.outcome != .later,
              let index = entries.firstIndex(where: { $0.id == reply.id }) else { return false }
        var entry = entries.remove(at: index)
        if reply.outcome == .rejected {
            // Keine Obergrenze: jede bleibt, bis sie weggetippt ist.
            rejected = rejectedEntries + [entry]
        } else {
            entry.answeredAt = date
            confirmed = Array((confirmedEntries + [entry]).suffix(30))
        }
        return true
    }

    /// Ein Stand des Telefons: was er als gebucht nennt, ist erledigt, auch
    /// wenn die Antwort noch unterwegs ist. Beantwortetes fällt außerdem weg,
    /// wenn der Stand die Buchung enthalten muss. Läuft deshalb nach jedem
    /// neuen Stand und nach jeder Antwort, egal was zuerst ankommt.
    @discardableResult
    mutating func confirm(_ ids: [UUID]?, generatedAt: Date? = nil) -> Bool {
        let before = self
        entries.removeAll { ids?.contains($0.id) == true }
        confirmed?.removeAll { entry in
            if ids?.contains(entry.id) == true { return true }
            guard let generatedAt, let answeredAt = entry.answeredAt else { return false }
            // Ein neueres Telefon nennt IDs: dann zählt nur ein Stand von
            // nach der Antwort.
            if ids != nil { return generatedAt > answeredAt }
            // Ein älteres nennt keine: ein Stand seit der ersten Übergabe
            // enthält die Buchung. Er kann vor der Antwort da gewesen sein.
            // `generatedAt` kommt nur auf die Sekunde genau an.
            guard let sent = entry.firstSentAt ?? entry.sentAt else { return generatedAt > answeredAt }
            return generatedAt.timeIntervalSince1970 >= sent.timeIntervalSince1970.rounded(.down)
        }
        return self != before
    }

    mutating func dismissRejected(_ id: UUID) {
        rejected?.removeAll { $0.id == id }
    }

    func jsonData() throws -> Data {
        try WatchJSON.encoder().encode(self)
    }

    static func decode(from data: Data) throws -> WatchExpenseQueue {
        try WatchJSON.decoder.decode(WatchExpenseQueue.self, from: data)
    }
}
