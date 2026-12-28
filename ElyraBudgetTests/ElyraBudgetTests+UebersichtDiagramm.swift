#if DEBUG
import Foundation
import SwiftData
import SwiftUI
import Testing
import UIKit
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    /// Saving behind a sheet used to crash inside Charts while it animated the
    /// overview's donut ("Double value cannot be converted to Int"). A crash
    /// ends the test run, so getting through is the check.
    /// The limit also counts the wait for the other window tests: on a slow
    /// build machine a good run took up to two and a half minutes in all.
    @Test(.timeLimit(.minutes(10)))
    func overviewSurvivesBudgetsComingAndGoingBehindASheet() async throws {
        // Its window becomes the key window: not while a focus test watches.
        try await WindowGate.shared.run { try await checkOverviewSurvivesBudgetsComingAndGoing() }
    }

    private func checkOverviewSurvivesBudgetsComingAndGoing() async throws {
        let container = try ModelContainer(
            for: Schema([
                UserSettings.self, BudgetGroup.self, BudgetGroupMonthlyAllocation.self,
                Budget.self, ElyraBudget.Transaction.self, FixedCost.self, SavingsGoal.self,
                SavingsContribution.self, SharedBudgetAreaTombstoneRecord.self
            ]),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
        let context = container.mainContext
        UserDefaults.standard.set(true, forKey: DemoData.launchKey)
        DemoData.seedIfRequested(context)
        UserDefaults.standard.removeObject(forKey: DemoData.launchKey)
        let group = try #require(try context.fetch(FetchDescriptor<BudgetGroup>()).first)
        let budgets = try context.fetch(FetchDescriptor<Budget>(sortBy: [SortDescriptor(\.sortOrder)]))

        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        let root = UIHostingController(
            rootView: NavigationStack { OverviewView(selectedGroup: .constant(group)) }
                .environment(\.appCurrencyCode, "EUR")
                .environment(ProAccessManager())
                .modelContainer(container)
        )
        window.rootViewController = root
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await Task.sleep(for: .seconds(1))

        for round in 1...24 {
            let sheet = UIViewController()
            sheet.view.backgroundColor = .systemBackground
            root.present(sheet, animated: true)
            try await Task.sleep(for: .milliseconds(600))
            // Every fourth round a budget loses its slice, every twelfth all do.
            if round.isMultiple(of: 4) {
                for transaction in try context.fetch(FetchDescriptor<ElyraBudget.Transaction>())
                where transaction.date.isInSameMonth(as: .now)
                    && (round.isMultiple(of: 12) || transaction.budget === budgets[round % budgets.count]) {
                    context.delete(transaction)
                }
            }
            if round.isMultiple(of: 2) { sheet.dismiss(animated: true) }
            if round.isMultiple(of: 3) { try await Task.sleep(for: .milliseconds(round % 11 * 30)) }
            context.insert(ElyraBudget.Transaction(
                title: "Test", amount: 500, date: .now,
                budget: budgets[round % budgets.count], group: group
            ))
            try context.save()
            if !round.isMultiple(of: 2) { sheet.dismiss(animated: true) }
            try await Task.sleep(for: .milliseconds(700))
        }
    }
}
#endif
