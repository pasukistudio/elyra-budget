import Foundation

/// Dates as the single day is named.
enum DayText {
    /// Weekday, day and month; the year only when it is not the current one.
    static func title(_ date: Date, now: Date = .now, calendar: Calendar = .autoupdatingCurrent) -> String {
        if calendar.isDate(date, equalTo: now, toGranularity: .year) {
            return date.formatted(.dateTime.weekday(.wide).day().month(.wide))
        }
        return date.formatted(.dateTime.weekday(.wide).day().month(.wide).year())
    }
}
