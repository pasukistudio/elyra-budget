import Foundation

/// When to ask for an App Store rating: only once the app has proven useful,
/// and rarely. The system additionally limits how often the dialog appears.
enum ReviewPrompt {
    static let firstSeenKey = "elyraBudget.review.firstSeen"
    static let lastAskedKey = "elyraBudget.review.lastAsked"

    static let minimumDays = 5
    static let minimumLaunches = 5
    static let minimumTransactions = 8
    static let daysBetweenRequests = 120

    /// `firstSeen` and `lastAsked` are seconds since 1970; 0 means never.
    static func shouldAsk(
        launches: Int,
        transactions: Int,
        firstSeen: TimeInterval,
        lastAsked: TimeInterval,
        now: Date = .now
    ) -> Bool {
        let day: TimeInterval = 86_400
        let time = now.timeIntervalSince1970
        guard firstSeen > 0,
              time - firstSeen >= Double(minimumDays) * day,
              launches >= minimumLaunches,
              transactions >= minimumTransactions else { return false }
        return lastAsked == 0 || time - lastAsked >= Double(daysBetweenRequests) * day
    }
}
