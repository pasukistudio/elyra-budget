import SwiftData
import SwiftUI
import os

struct SavingsEditorRequest: Identifiable {
    let id = UUID()
    let goal: SavingsGoal?
    let type: SavingsGoalType
    let group: BudgetGroup?
}

struct SavingsContributionRequest: Identifiable {
    let id = UUID()
    let goal: SavingsGoal
    let kind: SavingsContributionKind
}
