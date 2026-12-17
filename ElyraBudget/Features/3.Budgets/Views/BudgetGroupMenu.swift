import SwiftUI

struct BudgetGroupMenu: View {
    @Binding var selection: BudgetGroup?
    let groups: [BudgetGroup]
    /// The currency shown for the area on screen.
    let currencyCode: String
    let add: () -> Void
    let manage: () -> Void
    /// Opens the page of the selected area.
    let edit: (BudgetGroup) -> Void

    @Environment(\.dynamicTypeSize) private var typeSize
    private var showsName = true

    func showingName(_ showsName: Bool) -> Self {
        var menu = self
        menu.showsName = showsName
        return menu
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
                            Text(verbatim: "\(group.name) · \(group.currencyRawValue)")
                        } icon: {
                            icon(for: group)
                        }
                    }
                }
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
        } label: {
            label
        }
        .accessibilityLabel(accessibilityText)
        .accessibilityShowsLargeContentViewer {
            Label(selection?.name ?? String(localized: "Bereich auswählen"), systemImage: symbol)
        }
    }

    /// Name and currency; with large type or little room only the symbol.
    private var label: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol)
                .foregroundStyle(
                    selection.map { Color(hexString: $0.iconColorHex) } ?? .secondary
                )
            if let selection, showsName, !typeSize.isAccessibilitySize {
                Text(selection.name)
                    .fontWeight(.semibold)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    // Narrow enough to leave room for the title of the tab.
                    .frame(maxWidth: 96)
                    .fixedSize()
                Text(currencyCode)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .fixedSize()
            } else if selection == nil, showsName, !typeSize.isAccessibilitySize {
                Text("Bereich wählen")
                    .fontWeight(.semibold)
                    .foregroundStyle(.primary)
                    .fixedSize()
            }
            Image(systemName: "chevron.down")
                .font(.caption2.weight(.bold))
                .foregroundStyle(.secondary)
        }
        .font(.subheadline)
    }

    private var symbol: String {
        selection?.iconName ?? "person.2.fill"
    }

    private var accessibilityText: String {
        guard let selection else { return String(localized: "Bereich auswählen") }
        return String(localized: "Bereich \(selection.name), Währung \(currencyCode). Bereich wechseln")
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
