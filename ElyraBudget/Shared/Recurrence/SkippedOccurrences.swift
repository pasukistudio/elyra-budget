import Foundation

/// Occurrences of an automatic booking the user deleted on purpose. The
/// schedulers must not create them again. Stored as sorted "yyyy-MM-dd" days
/// separated by commas.
enum SkippedOccurrences {
    static func key(for date: Date, calendar: Calendar = .autoupdatingCurrent) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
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
}
