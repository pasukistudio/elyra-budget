import SwiftUI

/// Sorts the cards of the overview and shows or hides them. Every change applies
/// at once.
struct OverviewCardsSheet: View {
    let accent: Color

    @Environment(\.dismiss) private var dismiss
    @AppStorage(OverviewCardLayout.storageKey) private var layoutData = Data()

    private var layout: OverviewCardLayout {
        OverviewCardLayout(data: layoutData)
    }

    private func change(_ update: (inout OverviewCardLayout) -> Void) {
        var copy = layout
        update(&copy)
        layoutData = copy.data
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(layout.order) { card in
                        row(card)
                    }
                    .onMove { source, destination in
                        change { $0.move(fromOffsets: source, toOffset: destination) }
                    }
                } header: {
                    Text("Ziehen zum Sortieren")
                } footer: {
                    Text("Gilt für die Monatsansicht, die Tagesansicht bleibt gleich. Solange in einem Bereich noch nichts angelegt ist, fehlen die leeren Karten.")
                }

                Section {
                    Button("Standard wiederherstellen", systemImage: "arrow.counterclockwise") {
                        withAnimation { layoutData = OverviewCardLayout.standard.data }
                    }
                    .disabled(layout == .standard)
                    .accessibilityIdentifier("overview-cards-reset")
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Karten anpassen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                        .accessibilityIdentifier("overview-cards-done")
                }
            }
        }
        .tint(accent)
        .presentationDetents([.medium, .large])
    }

    private func row(_ card: OverviewCard) -> some View {
        Toggle(isOn: Binding(
            get: { layout.isVisible(card) },
            set: { visible in change { $0.setVisible(visible, for: card) } }
        )) {
            HStack(spacing: 12) {
                IconTile(symbol: card.symbol, color: accent, size: 30)
                Text(card.title)
                    .foregroundStyle(layout.isVisible(card) ? .primary : .secondary)
            }
        }
        .accessibilityIdentifier("overview-cards-toggle-\(card.rawValue)")
    }
}

#Preview {
    OverviewCardsSheet(accent: .blue)
}
