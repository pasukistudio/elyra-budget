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
            #expect(await wait { UIResponder.focusedTextInput is FocusingTextField })
            // Past the whole initial request, then the keyboard is closed.
            try await Task.sleep(for: .seconds(1))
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
            print("FOKUS rows", first, views(FocusingTextField.self, in: window).map(ObjectIdentifier.init), list.contentSize.height)
            try await Task.sleep(for: .seconds(1))
            #expect(!(UIResponder.focusedTextInput is FocusingTextField))
        }
    }
}
