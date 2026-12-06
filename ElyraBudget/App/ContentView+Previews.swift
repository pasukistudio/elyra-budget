import SwiftData
import SwiftUI

// MARK: - Previews

#Preview("Free – Deutsch") {
    ContentView()
        .environment(
            ProAccessManager()
        )
        .modelContainer(
            for: [
                UserSettings.self,
                BudgetGroup.self,
                Budget.self,
                Transaction.self,
                FixedCost.self,
                SavingsGoal.self,
                SavingsContribution.self,
                SharedBudgetAreaTombstoneRecord.self
            ],
            inMemory: true
        )
        .environment(
            \.locale,
            Locale(identifier: "de")
        )
}

#Preview("Onboarding – ContentView") {
    ContentView(showsOnboardingPreview: true)
        .environment(ProAccessManager())
        .modelContainer(
            for: [
                UserSettings.self,
                BudgetGroup.self,
                Budget.self,
                Transaction.self,
                FixedCost.self,
                SavingsGoal.self,
                SavingsContribution.self,
                SharedBudgetAreaTombstoneRecord.self
            ],
            inMemory: true
        )
        .environment(\.locale, Locale(identifier: "de"))
}

#Preview("Pro – Deutsch") {
    let proAccess = ProAccessManager()
    proAccess.hasPro = true

    return ContentView()
        .environment(proAccess)
        .modelContainer(
            for: [
                UserSettings.self,
                BudgetGroup.self,
                Budget.self,
                Transaction.self,
                FixedCost.self,
                SavingsGoal.self,
                SavingsContribution.self,
                SharedBudgetAreaTombstoneRecord.self
            ],
            inMemory: false
        )
        .environment(
            \.locale,
            Locale(identifier: "de")
        )
}

#Preview("Free – English") {
    ContentView()
        .environment(
            ProAccessManager()
        )
        .modelContainer(
            for: [
                UserSettings.self,
                BudgetGroup.self,
                Budget.self,
                Transaction.self,
                FixedCost.self,
                SavingsGoal.self,
                SavingsContribution.self,
                SharedBudgetAreaTombstoneRecord.self
            ],
            inMemory: true
        )
        .environment(
            \.locale,
            Locale(identifier: "en")
        )
}

#Preview("Pro – English") {
    let proAccess = ProAccessManager()
    proAccess.hasPro = true

    return ContentView()
        .environment(proAccess)
        .modelContainer(
            for: [
                UserSettings.self,
                BudgetGroup.self,
                Budget.self,
                Transaction.self,
                FixedCost.self,
                SavingsGoal.self,
                SavingsContribution.self,
                SharedBudgetAreaTombstoneRecord.self
            ],
            inMemory: true
        )
        .environment(
            \.locale,
            Locale(identifier: "en")
        )
}
