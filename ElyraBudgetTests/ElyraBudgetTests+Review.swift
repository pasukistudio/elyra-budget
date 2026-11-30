import Foundation
import Testing
@testable import ElyraBudget

extension ElyraBudgetTests {
    @Test func ratingIsOnlyRequestedAfterRealUseAndRarely() {
        let now = Date.now
        func ago(_ days: Double) -> TimeInterval { now.timeIntervalSince1970 - days * 86_400 }
        func ask(launches: Int = 6, transactions: Int = 10, first: TimeInterval, last: TimeInterval = 0) -> Bool {
            ReviewPrompt.shouldAsk(launches: launches, transactions: transactions, firstSeen: first, lastAsked: last, now: now)
        }

        #expect(ask(first: ago(6)))
        #expect(!ask(first: 0))
        #expect(!ask(first: ago(4)))
        #expect(!ask(launches: 4, first: ago(6)))
        #expect(!ask(transactions: 7, first: ago(6)))
        #expect(!ask(first: ago(200), last: ago(119)))
        #expect(ask(first: ago(200), last: ago(121)))
    }
}
