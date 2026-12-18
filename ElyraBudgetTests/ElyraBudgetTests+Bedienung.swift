import Foundation
import SwiftUI
import Testing
import UIKit
@testable import ElyraBudget

/// One after the other: the focus tests share the one keyboard of the app and
/// would take it from each other when they run side by side.
@MainActor
@Suite(.serialized)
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

    private func window(_ controller: UIViewController) throws -> UIWindow {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        return window
    }

    @Test func fieldLeavesTheFocusToAFieldChosenMeanwhile() async throws {
        let window = try window(UIViewController())
        defer { window.isHidden = true }
        let view = try #require(window.rootViewController?.view)
        let other = UITextField(frame: CGRect(x: 0, y: 100, width: 100, height: 40))
        view.addSubview(other)
        let field = FocusingTextField(frame: CGRect(x: 0, y: 40, width: 100, height: 40))
        field.focusesOnAppear = true
        view.addSubview(field)

        // The person taps before the field has taken the focus.
        #expect(other.becomeFirstResponder())
        try await Task.sleep(for: .seconds(1))

        #expect(other.isFirstResponder)
    }

    private struct TwoFields: View {
        @State private var first = ""
        @State private var second = ""

        var body: some View {
            VStack {
                TextField("Eins", text: $first).focused(onAppear: true)
                TextField("Zwei", text: $second)
            }
        }
    }

    private func textFields(in view: UIView) -> [UITextField] {
        (view as? UITextField).map { [$0] } ?? view.subviews.flatMap { textFields(in: $0) }
    }

    @Test func swiftUIFieldLeavesTheFocusToAFieldChosenMeanwhile() async throws {
        let window = try window(UIHostingController(rootView: TwoFields()))
        defer { window.isHidden = true }
        var fields: [UITextField] = []
        for _ in 0..<50 where fields.count < 2 || !fields[0].isFirstResponder {
            try await Task.sleep(for: .milliseconds(50))
            fields = textFields(in: window)
        }
        try #require(fields.count == 2 && fields[0].isFirstResponder)

        // Right after the focus arrived, while it is still being watched.
        #expect(fields[1].becomeFirstResponder())
        try await Task.sleep(for: .seconds(1))

        #expect(fields[1].isFirstResponder)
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
