import SwiftData
import SwiftUI
import os

struct BudgetGroupMenu: View {
    @Binding var selection: BudgetGroup?
    let groups: [BudgetGroup]
    let add: () -> Void
    let manage: () -> Void
    let settings: () -> Void
    /// Opens the page of the selected area.
    let edit: (BudgetGroup) -> Void

    init(
        selection: Binding<BudgetGroup?>,
        groups: [BudgetGroup],
        add: @escaping () -> Void = {},
        manage: @escaping () -> Void,
        settings: @escaping () -> Void = {},
        edit: @escaping (BudgetGroup) -> Void = { _ in }
    ) {
        _selection = selection
        self.groups = groups
        self.add = add
        self.manage = manage
        self.settings = settings
        self.edit = edit
    }

    var body: some View {
        Menu {
            if !groups.isEmpty {
                ForEach(groups) { group in
                    Button {
                        selection = group
                    } label: {
                        Label {
                            Text(group.name)
                        } icon: {
                            Image(systemName: group.iconName)
                        }
                    }
                }
            }

            if !groups.isEmpty {
                Divider()
            }
            if let selection {
                Button {
                    edit(selection)
                } label: {
                    Label("„\(selection.name)“ bearbeiten", systemImage: "pencil")
                }
            }
            Button(action: add) {
                Label("Neuen Bereich hinzufügen", systemImage: "plus")
            }
            Button(action: manage) {
                Label("Bereiche verwalten", systemImage: "slider.horizontal.3")
            }

            Button(action: settings) {
                Label("Einstellungen", systemImage: "gearshape")
            }
        } label: {
            Image(systemName: selection?.iconName ?? "person.2.fill")
            .foregroundStyle(
                selection.map { Color(hexString: $0.iconColorHex) } ?? .secondary
            )
        }
        .accessibilityLabel(selection?.name ?? "Bereich auswählen")
    }
}
