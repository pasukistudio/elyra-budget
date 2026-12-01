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
                    // A toggle in a menu puts the checkmark at the current area.
                    Toggle(isOn: Binding(
                        get: { selection?.id == group.id },
                        set: { isOn in
                            if isOn { selection = group }
                        }
                    )) {
                        Label {
                            Text(group.name)
                        } icon: {
                            icon(for: group)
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

    /// Menus draw symbols in one colour unless the image brings its own.
    private func icon(for group: BudgetGroup) -> Image {
        #if os(iOS)
        let color = UIColor(Color(hexString: group.iconColorHex))
        if let image = UIImage(systemName: group.iconName)?
            .withTintColor(color, renderingMode: .alwaysOriginal) {
            return Image(uiImage: image)
        }
        #endif
        return Image(systemName: group.iconName)
    }
}
