import Foundation

/// The limits a budget had, kept as `from:limit;from:limit` with month numbers
/// (Gregorian year * 12 + month - 1) and amounts with a point. An
/// entry goes from its month up to the next one; `0` as the first month means
/// from the beginning. Without an entry for a month the budget did not exist
/// yet. Empty: nothing recorded, the current limit goes for every month.
///
/// The server keeps the same text (`budgets.limit_history`) and writes it by
/// itself when an app that does not know it changes the limit, see
/// `supabase/design/budget-limit-history.sql`.
nonisolated enum BudgetLimits {
    struct Entry: Equatable {
        let from: Int
        var limit: Decimal
    }

    private static let posix = Locale(identifier: "en_US_POSIX")

    static func entries(in stored: String) -> [Entry] {
        stored.split(separator: ";").compactMap { part -> Entry? in
            let values = part.split(separator: ":")
            guard values.count == 2, let from = Int(values[0]),
                  let limit = Decimal(string: String(values[1]), locale: posix) else { return nil }
            return Entry(from: from, limit: limit)
        }
        .sorted { $0.from < $1.from }
    }

    static func text(_ entries: [Entry]) -> String {
        entries.map { "\($0.from):\(NSDecimalNumber(decimal: $0.limit).description(withLocale: posix))" }
            .joined(separator: ";")
    }

    /// The history of a budget made in this month.
    static func starting(with limit: Decimal, month: Int) -> String {
        text([Entry(from: month, limit: limit)])
    }

    /// Notes that `new` goes from `month` on. An entry of that month is
    /// replaced, never dropped, so a change taken back wins over the entry
    /// another device still has.
    static func recording(_ new: Decimal, instead old: Decimal, month: Int, in stored: String) -> String {
        var entries = entries(in: stored)
        if entries.isEmpty { entries = [Entry(from: 0, limit: old)] }
        guard let last = entries.last, last.limit != new else { return text(entries) }
        if last.from >= month {
            entries[entries.count - 1].limit = new
        } else {
            entries.append(Entry(from: month, limit: new))
        }
        return text(entries)
    }

    /// Both histories in one. For a month both know, the server counts.
    ///
    /// A history without a `0` comes from the app that made the budget, so if
    /// one side has none, the result has none: the other side only took the
    /// budget for an old one, as the server does if the first history did not
    /// arrive before a change. Otherwise what went before the first change is
    /// known best by the side that recorded the earlier one, or the server.
    static func merged(server: String, local: String) -> String {
        let theirs = entries(in: server)
        let ours = entries(in: local)
        guard !theirs.isEmpty else { return local }
        guard !ours.isEmpty, ours != theirs else { return server }

        let theirFirst = theirs.first { $0.from > 0 }?.from ?? .max
        let ourFirst = ours.first { $0.from > 0 }?.from ?? .max
        let isNew = theirs[0].from > 0 || ours[0].from > 0
        let start = isNew ? [] : (ourFirst < theirFirst ? ours : theirs).filter { $0.from == 0 }
        let known = Set(theirs.map(\.from))
        let all = theirs.filter { $0.from > 0 } + ours.filter { $0.from > 0 && !known.contains($0.from) }

        var result = start
        for entry in all.sorted(by: { $0.from < $1.from }) {
            // Only we know it, and it says nothing new.
            if !known.contains(entry.from), result.last?.limit == entry.limit { continue }
            result.append(entry)
        }
        return result == theirs ? server : text(result)
    }

    static func exists(
        in month: Date, history: String, now: Date = .now, calendar: Calendar = .autoupdatingCurrent
    ) -> Bool {
        guard let first = entries(in: history).first, first.from > 0 else { return true }
        let number = monthNumber(month, calendar)
        return number >= first.from || number >= monthNumber(now, calendar)
    }

    static func limit(
        in month: Date, history: String, current: Decimal, now: Date, calendar: Calendar
    ) -> Decimal {
        guard !history.isEmpty else { return current }
        let entries = entries(in: history)
        let number = monthNumber(month, calendar)
        guard !entries.isEmpty, number < monthNumber(now, calendar) else { return current }
        return entries.last { $0.from <= number }?.limit ?? 0
    }

    /// Always counted in the Gregorian calendar, as the server does, whatever
    /// calendar the device shows. Only the time zone comes from `calendar`.
    static func monthNumber(_ date: Date, _ calendar: Calendar = .autoupdatingCurrent) -> Int {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let parts = gregorian.dateComponents([.year, .month], from: date)
        return (parts.year ?? 0) * 12 + (parts.month ?? 1) - 1
    }
}
