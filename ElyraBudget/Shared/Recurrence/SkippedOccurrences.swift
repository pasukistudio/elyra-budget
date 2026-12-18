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
        stored.split(separator: ",").contains(Substring(key(for: date, calendar: calendar)))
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
        days.remove(key(for: date, calendar: calendar))
        return days.sorted().joined(separator: ",")
    }
}
