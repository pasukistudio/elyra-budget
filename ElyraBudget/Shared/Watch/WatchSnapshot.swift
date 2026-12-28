import Foundation

/// Kleiner Stand, den das Telefon der Uhr schickt. Die Uhr rechnet nicht
/// selbst, sie zeigt nur. Nur Foundation, damit die Datei auch im
/// Watch-Target liegen kann. Beträge stehen im JSON als Text ("12.50"),
/// damit nichts durch Gleitkommazahlen ungenau wird und die Android-Uhr
/// später dieselben Felder lesen kann.
nonisolated struct WatchSnapshot: Codable, Equatable {
    static let currentVersion = 1

    /// Statuswerte der Monatsanzeige, gleiche Namen wie `MonthlyBudgetStatus`.
    enum Status: String, Codable {
        case noLimit, green, orange, warning, exhausted, exceeded
    }

    struct BudgetLine: Codable, Equatable, Identifiable {
        var id: UUID
        var name: String
        var iconName: String
        var colorHex: String
        /// `0` heißt: kein Limit.
        var limit: Decimal
        var spent: Decimal
        /// Limit minus Ausgaben, bei Budgets ohne Limit `0`.
        var remaining: Decimal
        /// Stand des Budgets mit den Schwellen seines Bereichs, für die Farbe
        /// des Balkens. Fehlt bei einem älteren Stand des Telefons.
        var status: Status?
        /// Ein beendetes Budget, das diesen Monat noch zählt: die Uhr zeigt
        /// es, bietet es aber nicht mehr zum Buchen an.
        var isEnded: Bool?
    }

    /// Die Monatszahlen eines Bereichs, damit die Uhr ihn auch ohne Telefon
    /// anzeigen kann.
    struct Area: Codable, Equatable, Identifiable {
        var id: UUID
        var name: String
        var limit: Decimal
        var spent: Decimal
        var remaining: Decimal
        var status: Status
        var budgets: [BudgetLine]
        /// The currency of the area. Missing from a phone before areas had
        /// one: the snapshot's own currency applies then.
        var currencyCode: String?
        /// Symbol and colour of the area, for the choice on the watch.
        var iconName: String?
        var colorHex: String?
        /// Limit minus fixed costs, savings and everyday spending: what the
        /// watch spreads over the remaining days. Missing without a limit.
        var freeForDays: Decimal?
        /// Thresholds of the area in percent, so the watch can colour values
        /// after taking off expenses that still wait for the phone.
        var greenPercent: Int?
        var orangePercent: Int?
        /// IDs the area went by before (first sign-in on the phone).
        var formerIDs: [UUID]?

        func matches(_ id: UUID?) -> Bool {
            guard let id else { return false }
            return self.id == id || formerIDs?.contains(id) == true
        }
    }

    /// Platz im Application Context ist knapp (rund 65 KB).
    static let maximumBytes = 60_000

    var version: Int = WatchSnapshot.currentVersion
    var generatedAt: Date
    var currencyCode: String
    /// Ohne Pro bleiben alle Felder darunter leer, die Uhr zeigt nur den Hinweis.
    var hasPro: Bool
    var areaID: UUID?
    var areaName: String?
    var monthStart: Date?
    var limit: Decimal = 0
    var spent: Decimal = 0
    var remaining: Decimal = 0
    var status: Status = .noLimit
    var budgets: [BudgetLine] = []
    /// Alle aktiven Bereiche. Die Felder darüber gelten für den auf dem
    /// Telefon gewählten. Leer bei einem älteren Stand des Telefons.
    var areas: [Area] = []
    // Ab hier optional: ältere Uhren übergehen die Felder, ältere Telefone
    // schicken sie nicht.
    var freeForDays: Decimal?
    var greenPercent: Int?
    var orangePercent: Int?
    /// Zuletzt gebuchte Ausgaben der Uhr. Sie stecken schon in den Zahlen.
    var bookedExpenseIDs: [UUID]?

    /// Der Stand mit dem auf der Uhr gewählten Bereich. Ohne eigene Wahl,
    /// ohne Pro oder wenn es den Bereich nicht mehr gibt, bleibt es beim
    /// Bereich des Telefons.
    func showing(areaID selected: UUID?) -> WatchSnapshot {
        guard hasPro, let selected, let area = areas.first(where: { $0.matches(selected) }) else {
            return self
        }
        var copy = self
        copy.areaID = area.id
        copy.areaName = area.name
        copy.currencyCode = area.currencyCode ?? currencyCode
        copy.limit = area.limit
        copy.spent = area.spent
        copy.remaining = area.remaining
        copy.status = area.status
        copy.budgets = area.budgets
        copy.freeForDays = area.freeForDays
        copy.greenPercent = area.greenPercent
        copy.orangePercent = area.orangePercent
        return copy
    }

    /// Die Wahl der Uhr verfällt erst, wenn das Telefon eine Liste der
    /// Bereiche schickt, in der sie fehlt (gelöscht oder archiviert).
    func dropsSelection(_ selected: UUID) -> Bool {
        hasPro && !areas.isEmpty && !areas.contains { $0.matches(selected) }
    }

    /// Passt in den Application Context: bei sehr vielen Budgets fallen
    /// Bereiche vom Ende der Liste weg, der des Telefons bleibt.
    func fitting(maximumBytes: Int = WatchSnapshot.maximumBytes) -> WatchSnapshot {
        var copy = self
        while let data = try? copy.jsonData(), data.count > maximumBytes,
              let index = copy.areas.lastIndex(where: { $0.id != copy.areaID }) {
            copy.areas.remove(at: index)
        }
        return copy
    }

    /// Schnappschuss für Nutzer ohne Pro: keine Beträge, keine Namen.
    static func locked(currencyCode: String, generatedAt: Date) -> WatchSnapshot {
        WatchSnapshot(generatedAt: generatedAt, currencyCode: currencyCode, hasPro: false)
    }

    // MARK: - JSON

    func jsonData() throws -> Data {
        try WatchJSON.encoder(sortedKeys: true).encode(self)
    }

    static func decode(from data: Data) throws -> WatchSnapshot {
        try WatchJSON.decoder.decode(WatchSnapshot.self, from: data)
    }


    // MARK: - Beträge als Text

    enum CodingKeys: String, CodingKey {
        case version, generatedAt, currencyCode, hasPro, areaID, areaName
        case monthStart, limit, spent, remaining, status, budgets, areas
        case freeForDays, greenPercent, orangePercent, bookedExpenseIDs
    }

    init(
        generatedAt: Date,
        currencyCode: String,
        hasPro: Bool,
        areaID: UUID? = nil,
        areaName: String? = nil,
        monthStart: Date? = nil,
        limit: Decimal = 0,
        spent: Decimal = 0,
        remaining: Decimal = 0,
        status: Status = .noLimit,
        budgets: [BudgetLine] = [],
        areas: [Area] = []
    ) {
        self.generatedAt = generatedAt
        self.currencyCode = currencyCode
        self.hasPro = hasPro
        self.areaID = areaID
        self.areaName = areaName
        self.monthStart = monthStart
        self.limit = limit
        self.spent = spent
        self.remaining = remaining
        self.status = status
        self.budgets = budgets
        self.areas = areas
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version)
        generatedAt = try c.decode(Date.self, forKey: .generatedAt)
        currencyCode = try c.decode(String.self, forKey: .currencyCode)
        hasPro = try c.decode(Bool.self, forKey: .hasPro)
        areaID = try c.decodeIfPresent(UUID.self, forKey: .areaID)
        areaName = try c.decodeIfPresent(String.self, forKey: .areaName)
        monthStart = try c.decodeIfPresent(Date.self, forKey: .monthStart)
        limit = try c.decodeDecimal(.limit)
        spent = try c.decodeDecimal(.spent)
        remaining = try c.decodeDecimal(.remaining)
        status = try c.decode(Status.self, forKey: .status)
        budgets = try c.decode([BudgetLine].self, forKey: .budgets)
        areas = try c.decodeIfPresent([Area].self, forKey: .areas) ?? []
        freeForDays = try c.decodeDecimalIfPresent(.freeForDays)
        greenPercent = try c.decodeIfPresent(Int.self, forKey: .greenPercent)
        orangePercent = try c.decodeIfPresent(Int.self, forKey: .orangePercent)
        bookedExpenseIDs = try c.decodeIfPresent([UUID].self, forKey: .bookedExpenseIDs)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(version, forKey: .version)
        try c.encode(generatedAt, forKey: .generatedAt)
        try c.encode(currencyCode, forKey: .currencyCode)
        try c.encode(hasPro, forKey: .hasPro)
        try c.encodeIfPresent(areaID, forKey: .areaID)
        try c.encodeIfPresent(areaName, forKey: .areaName)
        try c.encodeIfPresent(monthStart, forKey: .monthStart)
        try c.encodeDecimal(limit, forKey: .limit)
        try c.encodeDecimal(spent, forKey: .spent)
        try c.encodeDecimal(remaining, forKey: .remaining)
        try c.encode(status, forKey: .status)
        try c.encode(budgets, forKey: .budgets)
        try c.encode(areas, forKey: .areas)
        try c.encodeDecimalIfPresent(freeForDays, forKey: .freeForDays)
        try c.encodeIfPresent(greenPercent, forKey: .greenPercent)
        try c.encodeIfPresent(orangePercent, forKey: .orangePercent)
        try c.encodeIfPresent(bookedExpenseIDs, forKey: .bookedExpenseIDs)
    }
}

nonisolated extension WatchSnapshot.Area {
    enum CodingKeys: String, CodingKey {
        case id, name, limit, spent, remaining, status, budgets, currencyCode
        case iconName, colorHex, freeForDays, greenPercent, orangePercent, formerIDs
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        currencyCode = try c.decodeIfPresent(String.self, forKey: .currencyCode)
        limit = try c.decodeDecimal(.limit)
        spent = try c.decodeDecimal(.spent)
        remaining = try c.decodeDecimal(.remaining)
        status = try c.decode(WatchSnapshot.Status.self, forKey: .status)
        budgets = try c.decode([WatchSnapshot.BudgetLine].self, forKey: .budgets)
        iconName = try c.decodeIfPresent(String.self, forKey: .iconName)
        colorHex = try c.decodeIfPresent(String.self, forKey: .colorHex)
        freeForDays = try c.decodeDecimalIfPresent(.freeForDays)
        greenPercent = try c.decodeIfPresent(Int.self, forKey: .greenPercent)
        orangePercent = try c.decodeIfPresent(Int.self, forKey: .orangePercent)
        formerIDs = try c.decodeIfPresent([UUID].self, forKey: .formerIDs)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encodeIfPresent(currencyCode, forKey: .currencyCode)
        try c.encodeDecimal(limit, forKey: .limit)
        try c.encodeDecimal(spent, forKey: .spent)
        try c.encodeDecimal(remaining, forKey: .remaining)
        try c.encode(status, forKey: .status)
        try c.encode(budgets, forKey: .budgets)
        try c.encodeIfPresent(iconName, forKey: .iconName)
        try c.encodeIfPresent(colorHex, forKey: .colorHex)
        try c.encodeDecimalIfPresent(freeForDays, forKey: .freeForDays)
        try c.encodeIfPresent(greenPercent, forKey: .greenPercent)
        try c.encodeIfPresent(orangePercent, forKey: .orangePercent)
        try c.encodeIfPresent(formerIDs, forKey: .formerIDs)
    }
}

nonisolated extension WatchSnapshot.BudgetLine {
    enum CodingKeys: String, CodingKey {
        case id, name, iconName, colorHex, limit, spent, remaining, status, isEnded
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        iconName = try c.decode(String.self, forKey: .iconName)
        colorHex = try c.decode(String.self, forKey: .colorHex)
        limit = try c.decodeDecimal(.limit)
        spent = try c.decodeDecimal(.spent)
        remaining = try c.decodeDecimal(.remaining)
        status = try c.decodeIfPresent(WatchSnapshot.Status.self, forKey: .status)
        isEnded = try c.decodeIfPresent(Bool.self, forKey: .isEnded)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(iconName, forKey: .iconName)
        try c.encode(colorHex, forKey: .colorHex)
        try c.encodeDecimal(limit, forKey: .limit)
        try c.encodeDecimal(spent, forKey: .spent)
        try c.encodeDecimal(remaining, forKey: .remaining)
        try c.encodeIfPresent(status, forKey: .status)
        try c.encodeIfPresent(isEnded, forKey: .isEnded)
    }
}

// MARK: - Dezimalzahlen als Text

nonisolated extension KeyedDecodingContainer {
    func decodeDecimal(_ key: Key) throws -> Decimal {
        let text = try decode(String.self, forKey: key)
        guard let value = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")) else {
            throw DecodingError.dataCorruptedError(
                forKey: key, in: self, debugDescription: "Kein Betrag: \(text)"
            )
        }
        return value
    }

    func decodeDecimalIfPresent(_ key: Key) throws -> Decimal? {
        contains(key) ? try decodeDecimal(key) : nil
    }
}

nonisolated extension KeyedEncodingContainer {
    mutating func encodeDecimal(_ value: Decimal, forKey key: Key) throws {
        try encode(WatchDecimalText.string(from: value), forKey: key)
    }

    mutating func encodeDecimalIfPresent(_ value: Decimal?, forKey key: Key) throws {
        if let value { try encodeDecimal(value, forKey: key) }
    }
}

nonisolated enum WatchDecimalText {
    static func string(from value: Decimal) -> String {
        NSDecimalNumber(decimal: value).description(withLocale: Locale(identifier: "en_US_POSIX"))
    }
}
