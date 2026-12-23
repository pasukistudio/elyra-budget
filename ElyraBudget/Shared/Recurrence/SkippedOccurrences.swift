import Foundation

/// Occurrences of an automatic booking the user deleted on purpose. The
/// schedulers must not create them again. Stored as sorted "yyyy-MM-dd" days
/// separated by commas.
enum SkippedOccurrences {
    static func key(for date: Date, calendar: Calendar = .autoupdatingCurrent) -> String {
        let day = OccurrenceDay.components(for: date, calendar: calendar)
        return String(format: "%04d-%02d-%02d", day.year, day.month, day.day)
    }

    static func contains(
        _ date: Date,
        in stored: String,
        calendar: Calendar = .autoupdatingCurrent
    ) -> Bool {
        let known = keys(for: date, calendar: calendar)
        return stored.split(separator: ",").contains { known.contains(String($0)) }
    }

    static func adding(
        _ date: Date,
        to stored: String,
        calendar: Calendar = .autoupdatingCurrent
    ) -> String {
        var days = Set(stored.split(separator: ",").map(String.init))
        days.insert(key(for: date, calendar: calendar))
        return days.sorted().joined(separator: ",")
    }

    static func removing(
        _ date: Date,
        from stored: String,
        calendar: Calendar = .autoupdatingCurrent
    ) -> String {
        var days = Set(stored.split(separator: ",").map(String.init))
        days.subtract(keys(for: date, calendar: calendar))
        return days.sorted().joined(separator: ",")
    }

    /// The key of the day, and what earlier versions wrote for it on devices
    /// that count years differently: in this device's calendar, or in the
    /// Buddhist one, which is common enough to arrive from another device.
    private static func keys(for date: Date, calendar: Calendar) -> Set<String> {
        let day = OccurrenceDay.components(for: date, calendar: calendar)
        var keys: Set<String> = [
            key(for: date, calendar: calendar),
            String(format: "%04d-%02d-%02d", day.year + 543, day.month, day.day),
        ]
        if calendar.identifier != .gregorian {
            let own = calendar.dateComponents(
                [.year, .month, .day], from: OccurrenceDay.start(of: date, calendar: calendar)
            )
            keys.insert(String(format: "%04d-%02d-%02d", own.year ?? 0, own.month ?? 0, own.day ?? 0))
        }
        return keys
    }
}
