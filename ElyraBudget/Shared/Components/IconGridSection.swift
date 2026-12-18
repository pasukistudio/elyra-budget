import SwiftUI

/// The icon choice of the editors: a grid of common icons and a button for
/// the full list. Every tile has a readable name and a selected state for
/// VoiceOver, and the tiles grow with the text size.
struct IconGridSection: View {
    @Binding var selection: String
    let color: Color
    var icons: [String] = CategoryIconLibrary.budgetFeatured

    @State private var showingAllIcons = false
    @Environment(\.locale) private var locale
    @ScaledMetric(relativeTo: .body) private var tileSize: CGFloat = 48

    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: tileSize), spacing: 12)]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Icon")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(icons, id: \.self) { iconName in
                    tile(iconName)
                }
            }

            Button {
                showingAllIcons = true
            } label: {
                HStack {
                    Text("Weitere Icons")
                        .foregroundStyle(.primary)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, 10)
        }
        .padding(.vertical, 6)
        .sheet(isPresented: $showingAllIcons) {
            IconPickerView(selectedIcon: $selection)
        }
    }

    private func tile(_ iconName: String) -> some View {
        let isSelected = selection == iconName
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

        return Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                selection = iconName
            }
        } label: {
            Image(systemName: iconName)
                .font(.body.weight(.semibold))
                .foregroundStyle(isSelected ? color : .secondary)
                .frame(width: tileSize, height: tileSize)
                .background(isSelected ? color.opacity(0.18) : Color.secondary.opacity(0.08), in: shape)
                .overlay {
                    if isSelected { shape.stroke(color, lineWidth: 2) }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(CategoryIconLibrary.displayName(for: iconName, locale: locale))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
