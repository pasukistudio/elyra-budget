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
        try await WindowGate.shared.run {
            try await checkFieldTakesTheFocusWhenItComesOnScreenLate()
        }
    }

    private func checkFieldTakesTheFocusWhenItComesOnScreenLate() async throws {
        let window = try await readyWindow(UIViewController())
        defer { window.isHidden = true }

        let field = FocusingTextField()
        field.focusesOnAppear = true
        // Later than the fixed delay of before.
        try await Task.sleep(for: .milliseconds(700))
        window.rootViewController?.view.addSubview(field)

        #expect(await wait { field.isFirstResponder })
    }

    private func window(_ controller: UIViewController) throws -> UIWindow {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        return window
    }

    /// Waits for a condition, but not longer than the limit. A fixed sleep is
    /// too short on a slow machine and too long on a fast one.
    private func wait(upTo seconds: Double = 10, _ condition: () -> Bool) async -> Bool {
        let end = ContinuousClock.now + .seconds(seconds)
        while !condition() {
            if ContinuousClock.now > end { return false }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return true
    }

    /// A window that is the key window of its scene, so that the keyboard and
    /// the responder chain are its own.
    private func readyWindow(_ controller: UIViewController) async throws -> UIWindow {
        let window = try window(controller)
        try #require(await wait { window.isKeyWindow }, "key window: \(String(describing: window.windowScene?.keyWindow))")
        return window
    }

    /// The field has the focus: asked again until the keyboard is there, as
    /// the system may refuse while the window is still coming up.
    private func focus(_ field: UITextField) async -> Bool {
        await wait {
            if !field.isFirstResponder { _ = field.becomeFirstResponder() }
            return field.isFirstResponder
        }
    }

    @Test func fieldLeavesTheFocusToAFieldChosenMeanwhile() async throws {
        try await WindowGate.shared.run {
            try await checkFieldLeavesTheFocusToAFieldChosenMeanwhile()
        }
    }

    private func checkFieldLeavesTheFocusToAFieldChosenMeanwhile() async throws {
        let window = try await readyWindow(UIViewController())
        defer { window.isHidden = true }
        let view = try #require(window.rootViewController?.view)
        let other = UITextField(frame: CGRect(x: 0, y: 100, width: 100, height: 40))
        view.addSubview(other)
        let field = FocusingTextField(frame: CGRect(x: 0, y: 40, width: 100, height: 40))
        let trace = FocusTrace(window: window, names: [("field", field), ("other", other)])
        trace.note("ready")
        trace.startSampling()
        defer { trace.stop() }
        field.focusesOnAppear = true
        view.addSubview(field)
        trace.note("field added")

        // The person taps before the field has taken the focus.
        let tapped = await focus(other)
        trace.note("other focused=\(tapped)")
        try #require(tapped, "\(trace.report)")

        // Time to watch: the field asks about every tenth of a second.
        try await Task.sleep(for: .seconds(1))
        trace.stop()
        Attachment.record(trace.report, named: "focus-trace-uikit.txt")
        #expect(!field.isFirstResponder, "\(trace.report)")
        #expect(other.isFirstResponder, "\(trace.report)")
    }

    @Test func fieldWaitsWhileAnotherWindowIsKey() async throws {
        try await WindowGate.shared.run {
            try await checkFieldWaitsWhileAnotherWindowIsKey()
        }
    }

    /// The first responder found is the key window's. With another window key
    /// none was found, and the field took the focus from the one chosen in its
    /// own window.
    private func checkFieldWaitsWhileAnotherWindowIsKey() async throws {
        let window = try await readyWindow(UIViewController())
        defer { window.isHidden = true }
        let view = try #require(window.rootViewController?.view)
        let other = UITextField(frame: CGRect(x: 0, y: 100, width: 100, height: 40))
        view.addSubview(other)
        try #require(await focus(other))

        let front = try self.window(UIViewController())
        defer { front.isHidden = true }
        try #require(await wait { front.isKeyWindow })

        let field = FocusingTextField(frame: CGRect(x: 0, y: 40, width: 100, height: 40))
        field.focusesOnAppear = true
        view.addSubview(field)
        try await Task.sleep(for: .seconds(1))
        #expect(!field.isFirstResponder)
        #expect(other.isFirstResponder)

        // Back in front: the person's choice still stands.
        front.isHidden = true
        try #require(await wait { window.isKeyWindow })
        try await Task.sleep(for: .seconds(1))
        #expect(!field.isFirstResponder)
        #expect(other.isFirstResponder)
    }

    @Test func initialFocusSteps() {
        let mine = UITextField()
        let chosen = UITextField()
        // Has it: holds.
        #expect(InitialFocus.step(focused: true, inKeyWindow: true, current: nil, initial: nil) == .hold)
        #expect(InitialFocus.step(focused: true, inKeyWindow: false, current: chosen, initial: nil) == .hold)
        // Nobody has it, or only the one from before: asks.
        #expect(InitialFocus.step(focused: false, inKeyWindow: true, current: nil, initial: nil) == .ask)
        #expect(InitialFocus.step(focused: false, inKeyWindow: true, current: mine, initial: mine) == .ask)
        // Another field was chosen meanwhile: stops.
        #expect(InitialFocus.step(focused: false, inKeyWindow: true, current: chosen, initial: nil) == .stop)
        #expect(InitialFocus.step(focused: false, inKeyWindow: true, current: chosen, initial: mine) == .stop)
        // Another window is key: what was found there says nothing, so waits.
        #expect(InitialFocus.step(focused: false, inKeyWindow: false, current: nil, initial: nil) == .wait)
        #expect(InitialFocus.step(focused: false, inKeyWindow: false, current: chosen, initial: nil) == .wait)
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
        try await WindowGate.shared.run {
            try await checkSwiftUIFieldLeavesTheFocusToAFieldChosenMeanwhile()
        }
    }

    private func checkSwiftUIFieldLeavesTheFocusToAFieldChosenMeanwhile() async throws {
        let window = try await readyWindow(UIHostingController(rootView: TwoFields()))
        defer { window.isHidden = true }
        try #require(await wait {
            let fields = textFields(in: window)
            return fields.count == 2 && fields[0].isFirstResponder
        })
        let fields = textFields(in: window)
        let trace = FocusTrace(window: window, names: [("first", fields[0]), ("second", fields[1])])
        trace.note("ready")
        trace.startSampling()
        defer { trace.stop() }

        // Right after the focus arrived, while it is still being watched.
        let tapped = await focus(fields[1])
        trace.note("second focused=\(tapped)")
        try #require(tapped, "\(trace.report)")
        try await Task.sleep(for: .seconds(1))
        trace.stop()
        Attachment.record(trace.report, named: "focus-trace-swiftui.txt")

        #expect(fields[1].isFirstResponder, "\(trace.report)")
        #expect(!fields[0].isFirstResponder, "\(trace.report)")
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
