import SwiftUI

/// Shared color selector used by editable entities throughout the app.
/// Presets are available to every user; arbitrary colors are a Pro feature.
struct PresetColorSelectionView: View {
    @Environment(ProAccessManager.self) private var proAccess

    @Binding var selection: String
    var title: LocalizedStringResource = "Icon-Farbe"
    /// An extra first swatch for the app's own colour.
    var standard: (hex: String, color: Color)? = nil
    var onSelectionChanged: ((String) -> Void)? = nil
    var columns: [GridItem] = Array(
        repeating: GridItem(.flexible(), spacing: 8),
        count: 5
    )

    @State private var showingProUpgrade = false

    private var selectedColor: Color {
        Color(hexString: selection)
    }

    private var customColorBinding: Binding<Color> {
        Binding(
            get: { selectedColor },
            set: { newColor in
                if let hex = newColor.toHex() {
                    selection = hex
                    onSelectionChanged?(hex)
                }
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.secondary)

            LazyVGrid(
                // Eleven swatches fit into two rows of six.
                columns: standard == nil
                    ? columns
                    : Array(repeating: GridItem(.flexible(), spacing: 4), count: 6),
                spacing: 10
            ) {
                if let standard {
                    swatch(hex: standard.hex, color: standard.color, title: "Elyra-Grün")
                }
                ForEach(ColorPreset.allCases) { preset in
                    swatch(hex: preset.hex, color: preset.color, title: preset.title)
                }
            }

            Divider()
                .padding(.vertical, 4)

            if proAccess.hasPro {
                ColorPicker(
                    selection: customColorBinding,
                    supportsOpacity: false
                ) {
                    Label("Eigene Farbe", systemImage: "paintpalette")
                }
                .padding(.trailing, 17)
            } else {
                Button {
                    showingProUpgrade = true
                } label: {
                    HStack(spacing: 10) {
                        Label("Eigene Farbe", systemImage: "paintpalette")
                        Spacer()
                        Text("PRO")
                            .font(.caption.bold())
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(.tint.opacity(0.15), in: Capsule())
                        Image(systemName: "lock.fill")
                            .foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                    .padding(.trailing, 17)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 6)
        .sheet(isPresented: $showingProUpgrade) {
            ProUpgradeView(feature: "Eigene Farben")
        }
    }

    private func swatch(hex: String, color: Color, title: LocalizedStringResource) -> some View {
        let isSelected = selection.caseInsensitiveCompare(hex) == .orderedSame

        return Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    selection = hex
                    onSelectionChanged?(hex)
                }
        } label: {
            ZStack {
                Circle()
                    .fill(color)
                    .frame(width: 36, height: 36)

                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
