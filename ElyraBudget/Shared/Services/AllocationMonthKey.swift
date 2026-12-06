import Foundation

/// Locale-independent keys for month allocations.
enum AllocationMonthKey {
    static func allocationKey(for monthStart: Date) -> String {
        monthKey(for: monthStart)
    }

    /// A locale-independent logical key for merging month allocations. The
    /// creator's calendar determines the logical month once; that key then
    /// travels in the payload and is used by every receiving device.
    static func monthKey(for date: Date, calendar: Calendar = .current) -> String {
        let components = calendar.dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", components.year ?? 0, components.month ?? 0)
    }

    /// Produces a date that remains in the same logical month worldwide.
    /// Noon UTC avoids falling into the previous or next month for all
    /// currently supported civil time zones.
    static func canonicalMonthStart(for monthKey: String) -> Date? {
        let components = monthKey.split(separator: "-", omittingEmptySubsequences: false)
        guard components.count == 2,
              let year = Int(components[0]),
              let month = Int(components[1]),
              (1...12).contains(month) else {
            return nil
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        return calendar.date(from: DateComponents(year: year, month: month, day: 1, hour: 12))
    }
}
