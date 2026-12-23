import Foundation

/// One column value as it travels to and from the server.
nonisolated enum SyncValue: Codable, Equatable, Sendable {
    case null
    case bool(Bool)
    case int(Int)
    case number(Decimal)
    case string(String)

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int.self) {
            self = .int(value)
        } else if let value = try? container.decode(Decimal.self) {
            self = .number(value)
        } else {
            self = .string(try container.decode(String.self))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .int(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        }
    }
}

typealias SyncRow = [String: SyncValue]

/// The synced tables, parents before children.
enum SyncTable: String, CaseIterable, Codable, Sendable {
    case households
    case budgets
    case fixedCosts = "fixed_costs"
    /// Fixed costs with a total. A table of their own, so older apps do not
    /// take them for fixed costs that repeat for ever.
    case installmentPlans = "installment_plans"
    case savingsGoals = "savings_goals"
    case transactions
    case contributions = "savings_contributions"
    case allocations = "monthly_allocations"

    /// Column that names the household a row belongs to.
    var householdColumn: String { self == .households ? "id" : "household_id" }
}

nonisolated extension Dictionary where Key == String, Value == SyncValue {
    func string(_ key: String) -> String? {
        if case .string(let value) = self[key] { return value }
        return nil
    }

    func uuid(_ key: String) -> UUID? { string(key).flatMap(UUID.init(uuidString:)) }

    func bool(_ key: String) -> Bool? {
        if case .bool(let value) = self[key] { return value }
        return nil
    }

    func int(_ key: String) -> Int? {
        if case .int(let value) = self[key] { return value }
        return nil
    }

    func decimal(_ key: String) -> Decimal? {
        switch self[key] {
        case .number(let value): return value
        case .int(let value): return Decimal(value)
        case .string(let value): return Decimal(string: value, locale: Locale(identifier: "en_US"))
        default: return nil
        }
    }

    var isDeleted: Bool { string("deleted_at") != nil }
}

/// Conversions between model values and column values.
nonisolated enum SyncFormat {
    static func value(_ string: String?) -> SyncValue { string.map(SyncValue.string) ?? .null }
    static func value(_ uuid: UUID?) -> SyncValue { uuid.map { .string(key($0)) } ?? .null }
    static func value(_ decimal: Decimal?) -> SyncValue { decimal.map(SyncValue.number) ?? .null }
    static func value(_ bool: Bool?) -> SyncValue { bool.map(SyncValue.bool) ?? .null }

    /// Postgres returns UUIDs in lowercase.
    static func key(_ uuid: UUID) -> String { uuid.uuidString.lowercased() }

    static func timestamp(_ date: Date) -> SyncValue {
        .string(date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
    }

    static func date(fromTimestamp text: String?) -> Date? {
        guard let text else { return nil }
        // Postgres sends microseconds and "+00:00"; both styles accept that.
        return (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text))
            ?? (try? Date.ISO8601FormatStyle().parse(text))
    }

    /// Years on the server are Gregorian, also when the device counts them
    /// differently (Buddhist, Japanese). The time zone stays the device's.
    static func gregorian(_ calendar: Calendar) -> Calendar {
        guard calendar.identifier != .gregorian else { return calendar }
        var result = Calendar(identifier: .gregorian)
        result.timeZone = calendar.timeZone
        return result
    }

    /// A calendar day, not an instant. A date stored in another zone keeps its
    /// day (see `OccurrenceDay`), so a trip does not move it by one day.
    static func day(_ date: Date?, calendar: Calendar = .autoupdatingCurrent) -> SyncValue {
        guard let date else { return .null }
        let parts = OccurrenceDay.components(for: date, calendar: gregorian(calendar))
        return .string(String(format: "%04d-%02d-%02d", parts.year, parts.month, parts.day))
    }

    /// The first of the month a month value belongs to. Month values are kept
    /// at noon UTC on the first. In UTC+1 and zones further east that instant already
    /// reads as the afternoon, which `day` takes for the following midnight and
    /// moves to the second. The server only accepts the first, so the month is
    /// read from the calendar month instead.
    static func monthStart(_ date: Date, calendar: Calendar = .autoupdatingCurrent) -> SyncValue {
        let parts = gregorian(calendar).dateComponents([.year, .month], from: date)
        return .string(String(format: "%04d-%02d-01", parts.year ?? 0, parts.month ?? 0))
    }

    static func date(fromDay text: String?, calendar: Calendar = .autoupdatingCurrent) -> Date? {
        let parts = (text ?? "").split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return gregorian(calendar).date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }
}
