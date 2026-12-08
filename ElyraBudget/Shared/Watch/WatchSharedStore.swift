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
}

/// Was die Complication zeigt, ohne Oberfläche: gut testbar.
struct WatchComplicationContent: Equatable {
    enum State: Equatable {
        /// Noch kein Stand vom Telefon.
        case empty
        /// Ohne Pro nur der Hinweis.
        case locked
        case budget
    }

    var state: State
    var areaName: String?
    var remaining: Decimal
    var currencyCode: String
    /// Anteil des Limits, der verbraucht ist, 0 bis 1.
    var usedFraction: Double
    var hasLimit: Bool
    var status: WatchSnapshot.Status

    /// Komplikation für einen Bereich. Ohne Wahl, und wenn es den Bereich
    /// nicht mehr gibt, gilt der erste (Reihenfolge wie in der App).
    init(snapshot: WatchSnapshot?, areaID: UUID?) {
        let areas = snapshot?.areas ?? []
        let shown = areas.contains { $0.id == areaID } ? areaID : areas.first?.id
        self.init(snapshot: snapshot?.showing(areaID: shown))
    }

    init(snapshot: WatchSnapshot?) {
        guard let snapshot else {
            self = WatchComplicationContent(
                state: .empty, areaName: nil, remaining: 0, currencyCode: "EUR",
                usedFraction: 0, hasLimit: false, status: .noLimit
            )
            return
        }
        guard snapshot.hasPro else {
            self = WatchComplicationContent(
                state: .locked, areaName: nil, remaining: 0, currencyCode: snapshot.currencyCode,
                usedFraction: 0, hasLimit: false, status: .noLimit
            )
            return
        }
        let limit = NSDecimalNumber(decimal: snapshot.limit).doubleValue
        let spent = NSDecimalNumber(decimal: snapshot.spent).doubleValue
        self = WatchComplicationContent(
            state: .budget,
            areaName: snapshot.areaName,
            remaining: snapshot.remaining,
            currencyCode: snapshot.currencyCode,
            usedFraction: limit > 0 ? min(max(spent / limit, 0), 1) : 0,
            hasLimit: snapshot.limit > 0,
            status: snapshot.status
        )
    }

    private init(
        state: State, areaName: String?, remaining: Decimal, currencyCode: String,
        usedFraction: Double, hasLimit: Bool, status: WatchSnapshot.Status
    ) {
        self.state = state
        self.areaName = areaName
        self.remaining = remaining
        self.currencyCode = currencyCode
        self.usedFraction = usedFraction
        self.hasLimit = hasLimit
        self.status = status
    }

    var remainingDouble: Double { NSDecimalNumber(decimal: remaining).doubleValue }
}
