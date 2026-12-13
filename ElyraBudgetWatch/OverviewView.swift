import SwiftUI

/// Rest des Monatsbudgets: Gesamtrest oben, darunter die Budgets des Bereichs.
struct OverviewView: View {
    let snapshot: WatchSnapshot
    @Environment(WatchStore.self) private var store
    @State private var capturing = false
    @State private var choosingArea = false

    private var money: FloatingPointFormatStyle<Double>.Currency {
        .currency(code: snapshot.currencyCode)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                header
                Button {
                    capturing = true
                } label: {
                    Label("Ausgabe", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                .tint(.accentColor)
                statusLines
                if !snapshot.budgets.isEmpty {
                    ForEach(snapshot.budgets) { line in
                        BudgetRow(line: line, currencyCode: snapshot.currencyCode)
                    }
                }
                Text("Stand \(snapshot.generatedAt, style: .relative)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle(snapshot.areaName ?? "Elyra Budget")
        .sheet(isPresented: $capturing) {
            ExpenseEntryView(snapshot: snapshot) { capturing = false }
        }
        .sheet(isPresented: $choosingArea) {
            AreaPickerView(snapshot: snapshot) { choosingArea = false }
        }
    }

    @ViewBuilder
    private var statusLines: some View {
        if let booked = store.lastBooked {
            UndoRow(request: booked)
        }
        if store.showsRejection {
            Text("Eine Ausgabe konnte am iPhone nicht gebucht werden.")
                .font(.caption2)
                .foregroundStyle(.red)
        }
        if !store.queue.isEmpty {
            Text("\(store.queue.pending.count) wartet auf das iPhone")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let name = snapshot.areaName {
                if snapshot.areas.count > 1 {
                    Button {
                        choosingArea = true
                    } label: {
                        HStack(spacing: 4) {
                            Text(name).lineLimit(1)
                            Image(systemName: "chevron.up.chevron.down")
                                .imageScale(.small)
                                .foregroundStyle(.green)
                        }
                        .font(.footnote)
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Bereich \(name)")
                    .accessibilityHint("Bereich wählen")
                } else {
                    Text(name)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Text(snapshot.remaining.asDouble, format: money)
                .font(.title2.bold())
                .foregroundStyle(statusColor)
                .minimumScaleFactor(0.6)
                .lineLimit(1)
            Text(snapshot.status == .noLimit ? "Kein Monatslimit" : "übrig im Monat")
                .font(.caption2)
                .foregroundStyle(.secondary)
            if snapshot.limit > 0 {
                ProgressView(value: min(max(snapshot.spent.asDouble / snapshot.limit.asDouble, 0), 1))
                    .tint(statusColor)
                Text("\(snapshot.spent.asDouble, format: money) von \(snapshot.limit.asDouble, format: money)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var statusColor: Color { snapshot.status.color }
}

/// Bereich nur für die Uhr wählen. Ohne eigene Wahl ist der Bereich des
/// iPhones angehakt, den die Uhr dann anzeigt.
private struct AreaPickerView: View {
    let snapshot: WatchSnapshot
    let onDone: () -> Void
    @Environment(WatchStore.self) private var store

    var body: some View {
        NavigationStack {
            List(snapshot.areas) { area in
                let isShown = area.id == snapshot.areaID
                Button {
                    store.selectArea(area.id)
                    onDone()
                } label: {
                    HStack {
                        Text(verbatim: area.name)
                        Spacer(minLength: 4)
                        if isShown {
                            Image(systemName: "checkmark")
                                .foregroundStyle(.green)
                        }
                    }
                }
                .accessibilityAddTraits(isShown ? .isSelected : [])
            }
            .navigationTitle("Bereich")
        }
    }
}

private struct BudgetRow: View {
    let line: WatchSnapshot.BudgetLine
    let currencyCode: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Image(systemName: line.iconName)
                    .foregroundStyle(Color(watchHex: line.colorHex))
                    .frame(width: 18)
                Text(line.name)
                    .font(.footnote)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(
                    (line.limit > 0 ? line.remaining : line.spent).asDouble,
                    format: .currency(code: currencyCode).precision(.fractionLength(0))
                )
                .font(.footnote.monospacedDigit())
                .foregroundStyle(line.limit > 0 && line.remaining < 0 ? .red : .primary)
            }
            if line.limit > 0 {
                ProgressView(value: min(max(line.spent.asDouble / line.limit.asDouble, 0), 1))
                    .tint(line.status?.color ?? Color(watchHex: line.colorHex))
            }
        }
    }
}

private extension WatchSnapshot.Status {
    var color: Color {
        switch self {
        case .noLimit: .primary
        case .green: .green
        case .orange: .orange
        case .warning, .exhausted, .exceeded: .red
        }
    }
}

extension Decimal {
    var asDouble: Double { NSDecimalNumber(decimal: self).doubleValue }
}

extension Color {
    init(watchHex hex: String) {
        let digits = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        var value: UInt64 = 0
        Scanner(string: digits).scanHexInt64(&value)
        self.init(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}
