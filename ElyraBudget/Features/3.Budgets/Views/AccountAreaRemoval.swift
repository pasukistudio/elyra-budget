import SwiftData
import SwiftUI

extension BudgetGroup {
    /// What goes with the area, for texts that ask before removing it.
    var contentsSummary: String {
        ContentsCount.summary(
            transactions: transactions?.count ?? 0, budgets: budgets?.count ?? 0,
            fixedCosts: fixedCosts?.count ?? 0, savingsGoals: savingsGoals?.count ?? 0
        )
    }
}

/// Counts with the right singular, for texts that list what an area holds.
enum ContentsCount {
    static func noun(_ count: Int, _ one: String, _ many: String) -> String {
        "\(count) \(count == 1 ? one : many)"
    }

    static func summary(transactions: Int, budgets: Int, fixedCosts: Int, savingsGoals: Int) -> String {
        [
            noun(transactions, "Buchung", "Buchungen"),
            noun(budgets, "Budget", "Budgets"),
            "\(fixedCosts) Fixkosten",
            noun(savingsGoals, "Sparziel", "Sparziele")
        ].joined(separator: ", ")
    }
}

/// What removing an area means after the switch, which depends on the account.
struct AccountRemovalText: Equatable {
    let button: String
    let confirm: String
    let message: String

    /// Nil where there is nothing to remove from here.
    init?(status: AccountAreaStatus, name: String, contents: String) {
        let lost = "Das lässt sich nicht rückgängig machen."
        switch status {
        case .checking, .member:
            return nil
        case .owner(let others):
            button = "Bereich überall löschen"
            confirm = "Überall löschen"
            let shared = others == 0
                ? ""
                : " Die anderen Mitglieder (\(others)) verlieren den Zugang; was schon auf ihren Geräten liegt, bleibt dort."
            message = "„\(name)“ wird aus deinem Konto und von diesem Gerät gelöscht, samt Belegen: \(contents).\(shared) \(lost)"
        case .notInAccount:
            button = "Bereich löschen"
            confirm = "Löschen"
            message = "„\(name)“ ist nicht in deinem Konto. Von diesem Gerät werden endgültig gelöscht: \(contents). \(lost)"
        case .signedOut:
            button = "Bereich löschen"
            confirm = "Löschen"
            message = "Von diesem Gerät werden endgültig gelöscht: \(contents). \(lost)"
        case .unknown:
            button = "Von diesem Gerät löschen"
            confirm = "Löschen"
            message = "Ob „\(name)“ in deinem Konto liegt, lässt sich gerade nicht prüfen. Von diesem Gerät werden gelöscht: \(contents). Was nicht abgeglichen wurde, ist dann verloren. Im Konto ändert sich nichts."
        }
    }
}

/// Removing an area, at the end of its page, once the app syncs with the account.
struct AccountAreaRemovalRows: View {
    let group: BudgetGroup
    let isLast: Bool
    let remove: (AreaRemoval) -> Void

    @Environment(\.modelContext) private var modelContext
    @State private var status = AccountAreaStatus.checking
    @State private var confirming = false
    @State private var isDeleting = false
    @State private var problem: String?

    private var text: AccountRemovalText? {
        AccountRemovalText(status: status, name: group.name, contents: group.contentsSummary)
    }

    var body: some View {
        if status == .checking {
            LabeledContent("Konto wird geprüft") { ProgressView() }
                .task { status = await AreaOwnership.status(of: group.id) }
        } else if status == .member {
            Text("Diesen Bereich verwaltet jemand anderes. Du kannst ihn unter „Teilen & Mitglieder“ verlassen.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        } else if let text {
            // The alert hangs on the button, not on the section.
            Button(role: .destructive) {
                confirming = true
            } label: {
                Label(isDeleting ? "Wird gelöscht …" : text.button, systemImage: "trash")
            }
            .disabled(isLast || isDeleting)
            .interactiveDismissDisabled(isDeleting)
            .alert("\(text.button)?", isPresented: $confirming) {
                Button(text.confirm, role: .destructive) { carryOut() }
                Button("Abbrechen", role: .cancel) {}
            } message: {
                Text("\(text.message)\n\nEine Sicherung kannst du vorher in den Einstellungen mit „Backup exportieren“ erstellen.")
            }
            if let problem {
                Label(AccountSharingText.problem(problem), systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
        }
    }

    private func carryOut() {
        guard case .owner = status else {
            remove(.delete)
            return
        }
        isDeleting = true
        problem = nil
        Task {
            defer { isDeleting = false }
            do {
                try await AreaOwnership.deleteInAccount(group, context: modelContext)
                // The page closes first, then the local copy goes.
                remove(.leave)
            } catch {
                problem = ServerMessage.german(error)
            }
        }
    }
}
