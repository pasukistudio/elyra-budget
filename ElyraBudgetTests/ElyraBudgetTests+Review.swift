import Foundation
import Testing
@testable import ElyraBudget

extension ElyraBudgetTests {
    @Test func theBrandGreenIsTheStandardAndPickedColoursStay() {
        // "blue" is what every profile starts with.
        #expect(BrandColor.selectedHex(rawValue: "blue", customHex: "#007AFF") == BrandColor.lightHex)
        #expect(BrandColor.selectedHex(rawValue: nil, customHex: "") == BrandColor.lightHex)
        #expect(BrandColor.selectedHex(rawValue: "custom", customHex: "#007AFF") == "#007AFF")
        #expect(BrandColor.selectedHex(rawValue: "red", customHex: "#007AFF") == "#FF3B30")
    }

    @Test func whatsNewIsShownOnceAndOnlyToExistingUsers() {
        #expect(WhatsNew.shouldShow(seenVersion: "", isSetUp: true))
        #expect(WhatsNew.shouldShow(seenVersion: "1.5.2", isSetUp: true))
        #expect(!WhatsNew.shouldShow(seenVersion: WhatsNew.version, isSetUp: true))
        #expect(!WhatsNew.shouldShow(seenVersion: "", isSetUp: false))
    }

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
