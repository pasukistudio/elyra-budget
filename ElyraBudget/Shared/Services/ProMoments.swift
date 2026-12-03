import Foundation

/// When to mention Pro. Never at launch, never as a pop-up.
enum ProMoments {
    /// The month before `date` is worth looking at during the first week of a
    /// new month. Returns its key once per month until dismissed.
    static func monthReviewKey(
        on date: Date,
        dismissed: String,
        hasPro: Bool,
        calendar: Calendar = .current
    ) -> String? {
        guard !hasPro, calendar.component(.day, from: date) <= 7 else { return nil }
        let parts = calendar.dateComponents([.year, .month], from: date)
        let key = "\(parts.year ?? 0)-\(parts.month ?? 0)"
        return key == dismissed ? nil : key
    }
}

/// Whether a shared area keeps syncing between people. One member with Pro is
/// enough. After Pro ends there are seven days of grace, then sharing pauses.
/// Nothing is ever deleted. The server has to supply the date; until it can
/// verify purchases this rule is not applied.
enum SharingAccess: Equatable {
    case active
    case grace(daysLeft: Int)
    case paused

    static let graceDays = 7

    /// `proUntil` is the latest date any member had or has Pro; `nil` means
    /// never. A lifetime purchase is `.distantFuture`.
    static func state(proUntil: Date?, now: Date = .now) -> SharingAccess {
        guard let proUntil else { return .paused }
        if proUntil >= now { return .active }
        let end = proUntil.addingTimeInterval(TimeInterval(graceDays) * 86_400)
        guard end > now else { return .paused }
        return .grace(daysLeft: Int((end.timeIntervalSince(now) / 86_400).rounded(.up)))
    }
}
