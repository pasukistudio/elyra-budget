import SwiftUI

/// Savings and fixed costs behind one switch. Both show how things stand
/// today, so there is no month to choose.
struct PlanView: View {
    @Binding var section: PlanSection
    @Binding var selectedGroup: BudgetGroup?
    @Binding var savingsManagementRequested: Bool
    @Binding var savingsArchiveRequested: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            switch section {
            case .savings:
                SavingsView(
                    managementRequested: $savingsManagementRequested,
                    archiveRequested: $savingsArchiveRequested,
                    selectedGroup: $selectedGroup
                )
            case .fixedCosts:
                FixedCostsView(selectedGroup: $selectedGroup)
            }
        }
        .rootHeader { sectionSwitch }
    }

    /// The segments of the system do not grow with the text, so accessibility
    /// sizes get two buttons.
    @ViewBuilder
    private var sectionSwitch: some View {
        if typeSize.isAccessibilitySize {
            VStack(spacing: 8) {
                ForEach(PlanSection.allCases) { choice in
                    Button {
                        section = choice
                    } label: {
                        Text(choice.title).frame(maxWidth: .infinity)
                    }
                    .designButtonStyle(prominent: section == choice)
                    .accessibilityAddTraits(section == choice ? .isSelected : [])
                }
            }
        } else {
            Picker("Ansicht", selection: $section) {
                ForEach(PlanSection.allCases) { section in
                    Text(section.title).tag(section)
                }
            }
            .pickerStyle(.segmented)
        }
    }
}
