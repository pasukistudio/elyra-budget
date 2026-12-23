import Foundation
import SwiftData
import SwiftUI
import Testing
import UIKit
@testable import ElyraBudget

@MainActor
struct EditorFokusTests {
    private func views<T: UIView>(_ type: T.Type, in view: UIView) -> [T] {
        ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { views(type, in: $0) }
    }

    private func wait(upTo seconds: Double = 10, _ condition: () -> Bool) async -> Bool {
        let end = ContinuousClock.now + .seconds(seconds)
        while ContinuousClock.now < end {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return condition()
    }

    /// As a slow machine does: no timer gets its turn during this time.
    private func keepMainThreadBusy(seconds: Double) {
        Thread.sleep(forTimeInterval: seconds)
    }

    private func keyWindow(_ controller: UIViewController) async throws -> UIWindow {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        try #require(await wait { window.isKeyWindow })
        return window
    }

    /// The keyboard was there long enough and is closed before the request has
    /// had its turns to notice. It must stay closed.
    @Test func closedKeyboardStaysClosedOnASlowDevice() async throws {
        try await WindowGate.shared.run {
            let window = try await keyWindow(UIViewController())
            defer {
                window.endEditing(true)
                window.isHidden = true
            }
            let field = FocusingTextField(frame: CGRect(x: 0, y: 40, width: 100, height: 40))
            field.focusesOnAppear = true
            window.rootViewController?.view.addSubview(field)
            try #require(await wait { field.isFirstResponder })

            keepMainThreadBusy(seconds: 0.6)
            window.endEditing(true)
            try await Task.sleep(for: .seconds(1))
            #expect(!field.isFirstResponder)
        }
    }

    private struct OneField: View {
        @State private var text = ""

        var body: some View {
            TextField("Eins", text: $text).focused(onAppear: true)
        }
    }

    @Test func closedKeyboardStaysClosedForASwiftUIFieldOnASlowDevice() async throws {
        try await WindowGate.shared.run {
            let window = try await keyWindow(UIHostingController(rootView: OneField()))
            defer {
                window.endEditing(true)
                window.isHidden = true
            }
            try #require(await wait { views(UITextField.self, in: window).first?.isFirstResponder == true })
            let field = try #require(views(UITextField.self, in: window).first)

            keepMainThreadBusy(seconds: 0.6)
            window.endEditing(true)
            try await Task.sleep(for: .seconds(1))
            #expect(!field.isFirstResponder)
        }
    }

    /// The amount row of a form is made again after scrolling away and back.
    /// It must not take the focus a second time.
    @Test func scrollingBackUpKeepsTheFocusWhereItIs() async throws {
        try await WindowGate.shared.run {
            let container = try ModelContainer(
                for: Schema([
                    UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
                    Budget.self, Transaction.self, FixedCost.self, SavingsGoal.self,
                    SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self
                ]),
                configurations: ModelConfiguration(isStoredInMemoryOnly: true)
            )
            let controller = UIHostingController(
                rootView: FixedCostEditorView(fixedCost: nil, budgets: [])
                    .modelContainer(container)
                    .environment(ProAccessManager())
            )
            let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: 375, height: 320)
            window.rootViewController = controller
            window.makeKeyAndVisible()
            defer {
                window.endEditing(true)
                window.isHidden = true
            }
            // CI prints this when the test fails: it shows who took the focus.
            let trace = FocusTrace(window: window, names: [])
            trace.startSampling()
            defer {
                trace.stop()
                Attachment.record(trace.report, named: "focus-trace-scrolling.txt")
            }
            #expect(await wait { UIResponder.focusedTextInput is FocusingTextField })
            // Past the whole initial request, then the keyboard is closed.
            try await Task.sleep(for: .seconds(1))
            trace.note("close keyboard")
            window.endEditing(true)
            #expect(await wait { UIResponder.focusedTextInput == nil })

            let list = try #require(views(UICollectionView.self, in: window).first)
            let first = views(FocusingTextField.self, in: window).map(ObjectIdentifier.init)
            let top = list.contentOffset
            // In steps, as a finger does: the rows above are let go on the way.
            for offset in stride(from: top.y, through: list.contentSize.height - list.bounds.height, by: 40) {
                list.setContentOffset(CGPoint(x: 0, y: offset), animated: false)
                try await Task.sleep(for: .milliseconds(30))
            }
            try await Task.sleep(for: .milliseconds(500))
            for offset in stride(from: list.contentOffset.y, through: top.y, by: -40) {
                list.setContentOffset(CGPoint(x: 0, y: offset), animated: false)
                try await Task.sleep(for: .milliseconds(30))
            }
            list.setContentOffset(top, animated: false)
            #expect(await wait { !views(FocusingTextField.self, in: window).isEmpty })
            trace.note("back at the top, field made again: \(first != views(FocusingTextField.self, in: window).map(ObjectIdentifier.init))")
            try await Task.sleep(for: .seconds(1))
            #expect(!(UIResponder.focusedTextInput is FocusingTextField))
        }
    }
}
