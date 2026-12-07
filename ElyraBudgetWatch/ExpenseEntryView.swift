import SwiftUI

/// Betrag eintippen (wie am Kartenterminal: die Ziffern schieben von rechts
/// nach, die letzten zwei sind Cent), dann das Budget wählen.
struct ExpenseEntryView: View {
    let snapshot: WatchSnapshot
    let onDone: () -> Void
    @Environment(WatchStore.self) private var store
    @State private var cents = 0
    @State private var choosingBudget = false

    private var amount: Decimal { Decimal(cents) / 100 }

    var body: some View {
        NavigationStack {
            if choosingBudget {
                budgetList
            } else {
                keypad
            }
        }
    }

    private var keypad: some View {
        VStack(spacing: 3) {
            Text(amount.asDouble, format: .currency(code: snapshot.currencyCode))
                .font(.title3.bold().monospacedDigit())
                .minimumScaleFactor(0.6)
                .lineLimit(1)
                .padding(.leading, 28)
            Grid(horizontalSpacing: 3, verticalSpacing: 3) {
                ForEach([[1, 2, 3], [4, 5, 6], [7, 8, 9]], id: \.self) { row in
                    GridRow {
                        ForEach(row, id: \.self) { digit in key("\(digit)") { press(digit) } }
                    }
                }
                GridRow {
                    Color.clear.frame(height: 1)
                    key("0") { press(0) }
                    key(systemImage: "delete.left") { cents /= 10 }
                }
            }
            Button("Weiter") { choosingBudget = true }
                .disabled(cents == 0)
                .buttonStyle(.borderedProminent)
                .tint(.accentColor)
                .controlSize(.small)
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(action: onDone) {
                    Image(systemName: "xmark")
                }
                .accessibilityLabel("Abbrechen")
            }
        }
    }

    private var budgetList: some View {
        List {
            ForEach(snapshot.budgets) { line in
                Button {
                    finish(line)
                } label: {
                    Label(line.name, systemImage: line.iconName)
                        .foregroundStyle(Color(watchHex: line.colorHex))
                }
            }
            Button("Ohne Budget") { finish(nil) }
        }
        .navigationTitle("Budget")
    }

    private func press(_ digit: Int) {
        // Maximal 9.999.999,99 – mehr tippt niemand auf der Uhr.
        guard cents < 100_000_000 else { return }
        cents = cents * 10 + digit
    }

    private func finish(_ budget: WatchSnapshot.BudgetLine?) {
        store.showsRejection = false
        store.book(amount: amount, budget: budget, areaID: snapshot.areaID)
        onDone()
    }

    private func key(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.body.monospacedDigit())
                .frame(maxWidth: .infinity, minHeight: 30)
                .background(.gray.opacity(0.25), in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
    }

    private func key(systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .frame(maxWidth: .infinity, minHeight: 30)
                .background(.gray.opacity(0.25), in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
    }
}

/// „Gebucht" mit Rückgängig, solange das Fenster offen ist.
struct UndoRow: View {
    let request: WatchExpenseRequest
    @Environment(WatchStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("Gebucht", systemImage: "checkmark.circle.fill")
                .font(.footnote)
                .foregroundStyle(.green)
            Button("Rückgängig") { store.undoLastBooking() }
                .font(.footnote)
        }
    }
}
