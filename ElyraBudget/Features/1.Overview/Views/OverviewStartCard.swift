import SwiftUI

/// What the overview of an area without a single booking offers as next step.
struct OverviewStart: Equatable {
    let offersBudget: Bool
    /// The cards would only say that there is nothing.
    let hidesEmptyCards: Bool

    /// Nil once something is booked.
    static func of(hasBookings: Bool, hasBudgets: Bool, hasPlans: Bool) -> OverviewStart? {
        guard !hasBookings else { return nil }
        return OverviewStart(offersBudget: !hasBudgets, hidesEmptyCards: !hasBudgets && !hasPlans)
    }
}

struct OverviewStartCard: View {
    let start: OverviewStart
    let addExpense: () -> Void
    let addBudget: () -> Void

    var body: some View {
        DesignCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("So geht’s los")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Text(start.offersBudget
                    ? "Erfasse deine erste Ausgabe. Mit einem Budget siehst du, wie viel noch übrig ist."
                    : "Erfasse deine erste Ausgabe, dann füllt sich die Übersicht.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Button(action: addExpense) {
                    Label("Erste Ausgabe erfassen", systemImage: "plus")
                        .frame(maxWidth: .infinity)
                }
                .designButtonStyle(prominent: true)
                .accessibilityIdentifier("overview-start-expense")
                if start.offersBudget {
                    Button(action: addBudget) {
                        Label("Budget anlegen", systemImage: "chart.pie")
                            .frame(maxWidth: .infinity)
                    }
                    .designButtonStyle()
                    .accessibilityIdentifier("overview-start-budget")
                }
            }
            .controlSize(.large)
        }
    }
}
