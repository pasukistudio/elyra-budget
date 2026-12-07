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
    }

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

    /// Schnappschuss für Nutzer ohne Pro: keine Beträge, keine Namen.
    static func locked(currencyCode: String, generatedAt: Date) -> WatchSnapshot {
        WatchSnapshot(generatedAt: generatedAt, currencyCode: currencyCode, hasPro: false)
    }

    // MARK: - JSON

    func jsonData() throws -> Data {
        try Self.encoder.encode(self)
    }

    static func decode(from data: Data) throws -> WatchSnapshot {
        try decoder.decode(WatchSnapshot.self, from: data)
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    // MARK: - Beträge als Text

    enum CodingKeys: String, CodingKey {
        case version, generatedAt, currencyCode, hasPro, areaID, areaName
        case monthStart, limit, spent, remaining, status, budgets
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
        budgets: [BudgetLine] = []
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
    }
}

nonisolated extension WatchSnapshot.BudgetLine {
    enum CodingKeys: String, CodingKey {
        case id, name, iconName, colorHex, limit, spent, remaining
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
}

nonisolated extension KeyedEncodingContainer {
    mutating func encodeDecimal(_ value: Decimal, forKey key: Key) throws {
        try encode(WatchDecimalText.string(from: value), forKey: key)
    }
}

nonisolated enum WatchDecimalText {
    static func string(from value: Decimal) -> String {
        NSDecimalNumber(decimal: value).description(withLocale: Locale(identifier: "en_US_POSIX"))
    }
}
