import Foundation
import Testing
@testable import ElyraBudget

@MainActor
struct BereichszeileTests {
    @Test func theRowSaysWithHowManyAnAreaIsShared() {
        #expect(AreaSharingSubtitle.text(for: .owner(others: 2), knownShared: true)
            == String(localized: "Geteilt mit \(2)"))
        #expect(AreaSharingSubtitle.text(for: .member, knownShared: false) == String(localized: "Geteilt"))
    }

    @Test func anAreaNobodyElseSeesSaysSo() {
        for status in [AccountAreaStatus.owner(others: 0), .signedOut, .notInAccount] {
            #expect(AreaSharingSubtitle.text(for: status, knownShared: false) == String(localized: "Nur du"))
        }
    }

    @Test func nothingIsClaimedWhileTheAccountCannotSay() {
        #expect(AreaSharingSubtitle.text(for: .checking, knownShared: false) == nil)
        #expect(AreaSharingSubtitle.text(for: .unknown, knownShared: false) == nil)
        #expect(AreaSharingSubtitle.text(for: .unknown, knownShared: true) == String(localized: "Geteilt"))
    }
}
