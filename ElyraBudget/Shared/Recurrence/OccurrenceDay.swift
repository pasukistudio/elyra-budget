import Foundation

/// The calendar day an occurrence belongs to, as a key.
///
/// Occurrences are stored as the instant of local midnight in the zone they
/// were created in. Read in another zone that instant can fall on the
/// evening of the day before (zone change to the west), which made an
/// already booked occurrence look unbooked and booked it a second time.
/// A date that sits exactly on a whole hour in the evening (13:00 to 23:00)
/// is therefore read as the following midnight, but only if a zone exists
/// that could have made it: after a long way east an evening is the midnight
/// of a zone far behind and already shows the right day. Everything else keeps the
/// day it shows: midnight of the current zone, noon, mornings (a zone change
/// to the east lands there and is already correct) and dates with minutes
/// (an edited booking time). Keys, and the IDs derived from them, do not
/// change for any of these.
///
/// Years, months and days are Gregorian on every device, also where the
/// device counts them differently (Buddhist, Japanese, Islamic): the keys
/// travel between devices.
nonisolated enum OccurrenceDay {
    /// Midnight of the day a stored occurrence or anchor belongs to, in the
    /// given calendar. For dates created in this zone this is `startOfDay`.
    static func start(of date: Date, calendar: Calendar) -> Date {
        let day = components(for: date, calendar: calendar)
        return gregorian(calendar).date(from: DateComponents(year: day.year, month: day.month, day: day.day))
            ?? calendar.startOfDay(for: date)
    }

    static func gregorian(_ calendar: Calendar) -> Calendar {
        guard calendar.identifier != .gregorian else { return calendar }
        var result = Calendar(identifier: .gregorian)
        result.timeZone = calendar.timeZone
        return result
    }

    /// The date a booking counts and is shown with. Automatic bookings carry
    /// the midnight of their occurrence, which west of the zone they were made
    /// in is the evening before, for the first of a month even the month
    /// before. `date` is moved to its occurrence's day only if it is that
    /// midnight; a day someone chose stays as it is.
    static func bookingDate(_ date: Date, occurrence: Date?, calendar: Calendar) -> Date {
        guard let occurrence else { return date }
        let day = start(of: date, calendar: calendar)
        guard day > date, day == start(of: occurrence, calendar: calendar) else { return date }
        return day
    }

    /// The date to store when the day of a booking with an occurrence was
    /// chosen by hand. The same day keeps the stored date. Another day is
    /// stored as one second past noon: it stays that day up to eleven hours
    /// east or west, and unlike midnight or noon it is a full hour in no zone,
    /// so `bookingDate` never takes it for an occurrence. Android does the same.
    static func storedDate(choosing day: Date, insteadOf date: Date, occurrence: Date?, calendar: Calendar) -> Date {
        guard let occurrence else { return day }
        let shown = bookingDate(date, occurrence: occurrence, calendar: calendar)
        if calendar.isDate(day, inSameDayAs: shown) { return date }
        return calendar.date(bySettingHour: 12, minute: 0, second: 1, of: day) ?? day
    }

    /// UTC+13, New Zealand in summer. Only a few islands are further east.
    private static let easternmostOffset = 13 * 3600

    static func components(for date: Date, calendar device: Calendar) -> (year: Int, month: Int, day: Int) {
        let calendar = gregorian(device)
        let parts = calendar.dateComponents(
            [.year, .month, .day, .hour, .minute, .second, .nanosecond],
            from: date
        )
        var day = date
        if let hour = parts.hour, hour >= 13,
           // The zone in which this instant was the following midnight.
           calendar.timeZone.secondsFromGMT(for: date) + (24 - hour) * 3600 <= easternmostOffset,
           parts.minute == 0, parts.second == 0,
           abs(parts.nanosecond ?? 0) < 1_000_000,
           let next = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: date)) {
            day = next
        }
        let result = calendar.dateComponents([.year, .month, .day], from: day)
        return (result.year ?? 0, result.month ?? 0, result.day ?? 0)
    }

    /// Marker of one occurrence of an item (fixed cost, savings goal): the
    /// item ID and the day, `<uuid>-<year>-<month>-<day>`. The format is
    /// stored in bookings and feeds `DeterministicID`, so it must not change.
    static func marker(id: UUID, date: Date, calendar: Calendar) -> String {
        "\(id.uuidString)-\(dayKey(for: date, calendar: calendar))"
    }

    /// The marker as earlier versions wrote it, counted in the device's own
    /// calendar. IDs of bookings made back then follow from it.
    static func legacyMarker(id: UUID, date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: start(of: date, calendar: calendar))
        return "\(id.uuidString)-\(parts.year ?? 0)-\(parts.month ?? 0)-\(parts.day ?? 0)"
    }

    /// `<year>-<month>-<day>` of the day an occurrence belongs to.
    static func dayKey(for date: Date, calendar: Calendar) -> String {
        let day = components(for: date, calendar: calendar)
        return "\(day.year)-\(day.month)-\(day.day)"
    }
}
