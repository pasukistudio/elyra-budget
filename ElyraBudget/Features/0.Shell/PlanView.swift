import SwiftUI

/// Savings and fixed costs behind one switch. Both show how things stand
/// today, so there is no month to choose.
struct PlanView: View {
    @Binding var section: PlanSection
    @Binding var selectedGroup: BudgetGroup?
    @Binding var savingsManagementRequested: Bool
    @Binding var savingsArchiveRequested: Bool

    var body: some View {
        Group {
            switch section {
            case .savings:
                SavingsView(
                    managementRequested: $savingsManagementRequested,
                    archiveRequested: $savingsArchiveRequested,
                    selectedDate: .constant(.now),
                    selectedGroup: $selectedGroup
                )
            case .fixedCosts:
                FixedCostsView(selectedGroup: $selectedGroup)
            }
        }
        .rootHeaderBar {
            Picker("Ansicht", selection: $section) {
                ForEach(PlanSection.allCases) { section in
                    Text(section.title).tag(section)
                }
            }
            .pickerStyle(.segmented)
        }
    }
}
