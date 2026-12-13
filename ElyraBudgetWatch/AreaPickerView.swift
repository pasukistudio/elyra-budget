import SwiftUI

/// Bereich nur für die Uhr wählen. Ohne eigene Wahl ist der Bereich des
/// iPhones angehakt, den die Uhr dann anzeigt.
struct AreaPickerView: View {
    let snapshot: WatchSnapshot
    let onDone: () -> Void
    @Environment(WatchStore.self) private var store

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(snapshot.areas) { area in
                        row(area)
                    }
                } footer: {
                    Text("Gilt nur für die Uhr. Komplikationen wählen ihren Bereich selbst.")
                }
            }
            .navigationTitle("Bereich")
        }
    }

    private func row(_ area: WatchSnapshot.Area) -> some View {
        let isShown = area.id == snapshot.areaID
        let code = area.currencyCode ?? snapshot.currencyCode
        return Button {
            store.selectArea(area.id)
            onDone()
        } label: {
            HStack(spacing: 7) {
                IconTile(
                    symbol: area.iconName ?? "folder.fill",
                    color: area.colorHex.map { Color(watchHex: $0) } ?? Color(white: 0.3)
                )
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 3) {
                        Text(verbatim: area.name)
                            .font(.footnote.weight(.semibold))
                            .lineLimit(1)
                        Text(verbatim: code)
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    if !snapshot.isOutdated(now: Date()) {
                        Text(verbatim: WatchText.standing(
                            limit: area.limit, spent: area.spent,
                            remaining: area.remaining, currencyCode: code
                        ))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(area.limit > 0 && area.remaining < 0 ? .red : .secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    }
                }
                Spacer(minLength: 2)
                if isShown {
                    Image(systemName: "checkmark")
                        .foregroundStyle(.tint)
                }
            }
        }
        .accessibilityAddTraits(isShown ? .isSelected : [])
    }
}
