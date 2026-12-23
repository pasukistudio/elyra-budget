import SwiftUI
import WatchKit

/// Betrag eintippen (wie am Kartenterminal: die Ziffern schieben von rechts
/// nach, die letzten zwei sind Cent), das Budget wählen, dann „Gebucht“.
struct ExpenseEntryView: View {
    /// Der Stand beim Öffnen. Er bleibt, sonst wechselten Bereich, Währung und
    /// Budgets mitten in der Eingabe, wenn das iPhone einen neuen schickt.
    @State private var snapshot: WatchSnapshot
    let onDone: () -> Void
    @Environment(WatchStore.self) private var store
    @State private var cents = 0
    @State private var path: [Step] = []
    @State private var booked: Booking?

    private enum Step: Hashable { case budget }

    private struct Booking {
        let request: WatchExpenseRequest
        let budgetName: String?
    }

    init(snapshot: WatchSnapshot, onDone: @escaping () -> Void) {
        _snapshot = State(initialValue: snapshot)
        self.onDone = onDone
    }

    private var amount: Decimal { Decimal(cents) / 100 }
    private var amountText: String { WatchText.money(amount, snapshot.currencyCode) }

    var body: some View {
        if let booked {
            BookedView(
                request: booked.request, budgetName: booked.budgetName,
                currencyCode: snapshot.currencyCode, onDone: onDone
            )
        } else {
            NavigationStack(path: $path) {
                keypad
                    .navigationDestination(for: Step.self) { _ in budgetList }
            }
        }
    }

    // MARK: - Betrag

    private var keypad: some View {
        VStack(spacing: 3) {
            Text(verbatim: amountText)
                .font(.title2.bold().monospacedDigit())
                .minimumScaleFactor(0.5)
                .lineLimit(1)
            Grid(horizontalSpacing: 3, verticalSpacing: 3) {
                ForEach([[1, 2, 3], [4, 5, 6], [7, 8, 9]], id: \.self) { row in
                    GridRow {
                        ForEach(row, id: \.self) { digit in
                            key { Text(verbatim: "\(digit)") } action: { press(digit) }
                        }
                    }
                }
                GridRow {
                    Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                    key { Text(verbatim: "0") } action: { press(0) }
                    key { Image(systemName: "delete.left") } action: { cents /= 10 }
                        .accessibilityLabel("Löschen")
                }
            }
        }
        .padding(.horizontal, 2)
        // Die unterste Reihe bleibt über der Rundung des Displays.
        .padding(.bottom, 8)
        .ignoresSafeArea(.container, edges: .bottom)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(action: onDone) {
                    Image(systemName: "xmark")
                }
                .accessibilityLabel("Abbrechen")
            }
            ToolbarItem(placement: .confirmationAction) {
                Button {
                    path = [.budget]
                } label: {
                    Image(systemName: "chevron.right")
                }
                .tint(.accentColor)
                .disabled(cents == 0)
                .handGestureShortcut(.primaryAction, isEnabled: cents > 0 && path.isEmpty)
                .accessibilityLabel("Weiter")
            }
        }
    }

    private func key<Label: View>(
        @ViewBuilder label: () -> Label, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            label()
                .font(.title3.weight(.medium).monospacedDigit())
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(white: 0.17), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func press(_ digit: Int) {
        // Maximal 9.999.999,99 – mehr tippt niemand auf der Uhr.
        guard cents < 100_000_000 else { return }
        cents = cents * 10 + digit
    }

    // MARK: - Budget

    private var lastUsed: WatchSnapshot.BudgetLine? {
        let id = store.lastBudgetID(areaID: snapshot.areaID)
        return snapshot.bookableBudgets.first { $0.id == id }
    }

    private var budgetList: some View {
        List {
            if let lastUsed {
                Section("Zuletzt benutzt") {
                    budgetButton(lastUsed)
                }
            }
            Section(lastUsed == nil ? "Budget" : "Alle Budgets") {
                ForEach(snapshot.bookableBudgets.filter { $0.id != lastUsed?.id }) { line in
                    budgetButton(line)
                }
                Button {
                    finish(nil)
                } label: {
                    HStack(spacing: 7) {
                        IconTile(symbol: "minus", color: Color(white: 0.3))
                        Text("Ohne Budget")
                            .font(.footnote.weight(.semibold))
                    }
                }
            }
        }
        .navigationTitle(Text(verbatim: amountText))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func budgetButton(_ line: WatchSnapshot.BudgetLine) -> some View {
        Button {
            finish(line)
        } label: {
            HStack(spacing: 7) {
                IconTile(symbol: line.iconName, color: Color(watchHex: line.colorHex))
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: line.name)
                        .font(.footnote.weight(.semibold))
                        .lineLimit(1)
                    if !snapshot.isOutdated(now: Date()) {
                        Text(verbatim: WatchText.standing(
                            limit: line.limit, spent: line.spent,
                            remaining: line.remaining, currencyCode: snapshot.currencyCode
                        ))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(line.limit > 0 && line.remaining < 0 ? .red : .secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    }
                }
            }
        }
    }

    private func finish(_ budget: WatchSnapshot.BudgetLine?) {
        guard let request = store.book(
            amount: amount, budget: budget, areaID: snapshot.areaID, currencyCode: snapshot.currencyCode
        ) else { return onDone() }
        WKInterfaceDevice.current().play(.success)
        booked = Booking(request: request, budgetName: budget?.name)
    }
}

/// „Gebucht“: der Ring läuft ab, solange „Rückgängig“ möglich ist. Danach
/// bleibt das Blatt noch kurz stehen, damit ein später Tipp nicht den Knopf
/// darunter trifft, und geht dann zurück zur Übersicht.
private struct BookedView: View {
    let request: WatchExpenseRequest
    let budgetName: String?
    let currencyCode: String
    let onDone: () -> Void
    @Environment(WatchStore.self) private var store
    @State private var left: Double = 1
    /// Das Rückgängig-Fenster ist vorbei.
    @State private var closed = false
    /// Jemand wollte zurücknehmen, als es nicht mehr ging.
    @State private var failed = false

    private var compact: Bool { WatchLayout.isCompact }

    private var caption: String {
        guard let budgetName else { return String(localized: "gebucht") }
        return String(localized: "in \(budgetName) gebucht")
    }

    var body: some View {
        ScrollView {
            VStack(spacing: compact ? 2 : 4) {
                ZStack {
                    Circle().stroke(.green.opacity(0.22), lineWidth: 6)
                    Circle()
                        .trim(from: 0, to: left)
                        .stroke(.green, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Image(systemName: "checkmark")
                        .font(.title2.bold())
                        .foregroundStyle(.green)
                }
                .frame(width: compact ? 44 : 62, height: compact ? 44 : 62)
                .padding(3)
                .accessibilityHidden(true)
                VStack(spacing: 0) {
                    Text(verbatim: WatchText.money(request.amount, currencyCode))
                        .font(.title3.bold().monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text(verbatim: caption)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                }
                .accessibilityElement(children: .combine)
                undoArea
                    .padding(.top, compact ? 0 : 4)
            }
        }
        .task {
            let remaining = WatchExpenseQueue.undoWindow - Date().timeIntervalSince(request.createdAt)
            guard remaining > 0 else { return onDone() }
            left = remaining / WatchExpenseQueue.undoWindow
            withAnimation(.linear(duration: remaining)) { left = 0 }
            try? await Task.sleep(for: .seconds(remaining + WatchExpenseQueue.undoGrace))
            guard !Task.isCancelled else { return }
            closed = true
            try? await Task.sleep(for: .seconds(1.5))
            // Ein Hinweis bleibt, bis er gelesen ist.
            guard !Task.isCancelled, !failed else { return }
            onDone()
        }
    }

    /// Richtet sich nach der Warteschlange: was schon übergeben ist, bietet
    /// kein „Rückgängig“ mehr an.
    @ViewBuilder
    private var undoArea: some View {
        if failed {
            VStack(spacing: 4) {
                // Nur „übergeben“ sagen, wenn es stimmt.
                Group {
                    if store.queue.isHandedOver(request.id) {
                        handedOverText
                    } else {
                        notice("Nicht mehr rückgängig. Nach der Übertragung am iPhone löschen.")
                    }
                }
                .foregroundStyle(.orange)
                Button("OK", action: onDone)
            }
        } else if closed {
            // Nimmt den Platz des Knopfs ein und schluckt einen späten Tipp.
            Button(action: undo) {
                Text("Gespeichert")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else if store.queue.isHandedOver(request.id) {
            handedOverText.foregroundStyle(.secondary)
        } else {
            Button("Rückgängig", action: undo)
        }
    }

    private var handedOverText: some View {
        notice("Schon ans iPhone übergeben. Bitte dort löschen.")
    }

    private func notice(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.footnote)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func undo() {
        if store.undo(request) {
            WKInterfaceDevice.current().play(.click)
            onDone()
        } else {
            WKInterfaceDevice.current().play(.failure)
            failed = true
        }
    }
}
