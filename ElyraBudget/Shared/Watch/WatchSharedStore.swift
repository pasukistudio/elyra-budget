import Foundation

/// Gemeinsamer Speicher von Uhr-App und Complication (nur auf der Uhr, die
/// App-Gruppe geht nicht zum Telefon). Die Uhr-App schreibt den letzten
/// Stand des Telefons hinein, die Complication liest ihn.
nonisolated struct WatchSharedStore {
    static let appGroup = "group.de.pasukistudio.elyrabudget.watch"
    /// Dev- und Store-App teilen sich die App-Gruppe, wenn beide auf einer
    /// Uhr liegen. Der Schlüssel hält ihre Stände auseinander.
    static func key(bundleID: String?) -> String {
        bundleID?.hasPrefix("de.pasukistudio.elyrabudget.dev.") == true
            ? "complication.snapshot.dev" : "complication.snapshot"
    }
    static var snapshotKey: String { key(bundleID: Bundle.main.bundleIdentifier) }

    static var pendingKey: String { snapshotKey + ".pending" }

    private let defaults: UserDefaults

    init(defaults: UserDefaults? = UserDefaults(suiteName: WatchSharedStore.appGroup)) {
        self.defaults = defaults ?? .standard
    }

    func save(_ snapshot: WatchSnapshot) {
        guard let data = try? snapshot.jsonData() else { return }
        defaults.set(data, forKey: Self.snapshotKey)
    }

    func load() -> WatchSnapshot? {
        guard let data = defaults.data(forKey: Self.snapshotKey) else { return nil }
        return try? WatchMessage.snapshot(fromData: data)
    }

    /// Ausgaben, die noch auf das Telefon warten: die Komplikation zieht sie
    /// wie die Uhr-App sofort ab.
    func savePending(_ requests: [WatchExpenseRequest]) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(requests) else { return }
        defaults.set(data, forKey: Self.pendingKey)
    }

    func loadPending() -> [WatchExpenseRequest] {
        guard let data = defaults.data(forKey: Self.pendingKey) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([WatchExpenseRequest].self, from: data)) ?? []
    }
}

/// Wege von der Komplikation in die Uhr-App.
nonisolated enum WatchLink {
    static let addExpense = URL(string: "elyrabudget-watch://add")!
}

/// Was die Complication zeigt, ohne Oberfläche: gut testbar.
struct WatchComplicationContent: Equatable {
    enum State: Equatable {
        /// Noch kein Stand vom Telefon.
        case empty
        /// Ohne Pro nur der Hinweis.
        case locked
        /// Der Stand stammt aus einem früheren Monat: keine Zahlen.
        case newMonth
        case budget
    }

    var state: State
    var areaName: String?
    var remaining: Decimal = 0
    var spent: Decimal = 0
    var currencyCode: String = "EUR"
    /// Anteil des Limits, der verbraucht ist, 0 bis 1.
    var usedFraction: Double = 0
    var hasLimit = false
    var status: WatchSnapshot.Status = .noLimit
    /// Wann das Telefon den Stand geschickt hat.
    var generatedAt: Date?

    /// Komplikation für einen Bereich. Ohne Wahl, und wenn es den Bereich
    /// nicht mehr gibt, gilt der erste (Reihenfolge wie in der App).
    init(
        snapshot: WatchSnapshot?, areaID: UUID?, pending: [WatchExpenseRequest] = [],
        now: Date = Date(), calendar: Calendar = .autoupdatingCurrent
    ) {
        let areas = snapshot?.areas ?? []
        let shown = areas.contains { $0.id == areaID } ? areaID : areas.first?.id
        self.init(
            snapshot: snapshot?.applying(pending, calendar: calendar).showing(areaID: shown),
            now: now, calendar: calendar
        )
    }

    init(snapshot: WatchSnapshot?, now: Date = Date(), calendar: Calendar = .autoupdatingCurrent) {
        guard let snapshot else {
            state = .empty
            return
        }
        currencyCode = snapshot.currencyCode
        guard snapshot.hasPro else {
            state = .locked
            return
        }
        areaName = snapshot.areaName
        generatedAt = snapshot.generatedAt
        guard !snapshot.isOutdated(now: now, calendar: calendar) else {
            state = .newMonth
            return
        }
        state = .budget
        remaining = snapshot.remaining
        spent = snapshot.spent
        usedFraction = min(max(snapshot.usedShare, 0), 1)
        hasLimit = snapshot.limit > 0
        status = snapshot.status
    }

    var remainingDouble: Double { NSDecimalNumber(decimal: remaining).doubleValue }
    var spentDouble: Double { NSDecimalNumber(decimal: spent).doubleValue }
}
