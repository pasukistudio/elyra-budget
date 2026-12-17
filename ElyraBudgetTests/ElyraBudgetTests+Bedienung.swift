import Foundation
import Testing
import UIKit
@testable import ElyraBudget

@MainActor
struct BedienungTests {
    @Test func editorValuesNoticeAChange() {
        let opened = EditorValues(["", nil as Decimal?, false])
        #expect(opened == EditorValues(["", nil as Decimal?, false]))
        #expect(opened != EditorValues(["Brot", nil as Decimal?, false]))
        #expect(opened != EditorValues(["", Decimal(5), false]))
        #expect(opened != EditorValues(["", nil as Decimal?, true]))
    }

    @Test func editorValuesIgnoreWhatIsNotSaved() {
        // Spaces around a text, and an amount typed and deleted again.
        #expect(EditorValues(["Brot", nil as Decimal?]) == EditorValues([" Brot ", Decimal.zero]))
    }

    @Test func fieldTakesTheFocusWhenItComesOnScreenLate() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIViewController()
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        let field = FocusingTextField()
        field.focusesOnAppear = true
        // Later than the fixed delay of before.
        try await Task.sleep(for: .milliseconds(700))
        window.rootViewController?.view.addSubview(field)

        for _ in 0..<50 where !field.isFirstResponder {
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(field.isFirstResponder)
    }

    @Test func overviewOffersTheNextStepOnlyWithoutABooking() {
        #expect(OverviewStart.of(hasBookings: true, hasBudgets: false, hasPlans: false) == nil)
        #expect(
            OverviewStart.of(hasBookings: false, hasBudgets: false, hasPlans: false)
                == OverviewStart(offersBudget: true, hidesEmptyCards: true)
        )
        #expect(
            OverviewStart.of(hasBookings: false, hasBudgets: true, hasPlans: false)
                == OverviewStart(offersBudget: false, hidesEmptyCards: false)
        )
        #expect(
            OverviewStart.of(hasBookings: false, hasBudgets: false, hasPlans: true)
                == OverviewStart(offersBudget: true, hidesEmptyCards: false)
        )
    }
}
