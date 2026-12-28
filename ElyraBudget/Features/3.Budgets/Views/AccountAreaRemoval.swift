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
    /// Kept for callers that still pass their own words.
    static func noun(_ count: Int, _ one: String, _ many: String) -> String {
        "\(count) \(count == 1 ? one : many)"
    }

    static func transactions(_ count: Int) -> String { String(localized: "\(count) Buchungen") }
    static func budgets(_ count: Int) -> String { String(localized: "\(count) Budgets") }
    static func fixedCosts(_ count: Int) -> String { String(localized: "\(count) Fixkosten") }
    static func savingsGoals(_ count: Int) -> String { String(localized: "\(count) Sparziele") }
    static func contributions(_ count: Int) -> String { String(localized: "\(count) Beiträge") }

    static func summary(transactions: Int, budgets: Int, fixedCosts: Int, savingsGoals: Int) -> String {
        [
            Self.transactions(transactions),
            Self.budgets(budgets),
            Self.fixedCosts(fixedCosts),
            Self.savingsGoals(savingsGoals)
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
        switch status {
        case .checking, .member:
            return nil
        case .owner(let others):
            button = String(localized: "Bereich überall löschen")
            confirm = String(localized: "Überall löschen")
            message = others == 0
                ? String(localized: "„\(name)“ wird aus deinem Konto und von diesem Gerät gelöscht, samt Belegen: \(contents). Das lässt sich nicht rückgängig machen.")
                : String(localized: "„\(name)“ wird aus deinem Konto und von diesem Gerät gelöscht, samt Belegen: \(contents). Die anderen Mitglieder (\(others)) verlieren den Zugang; was schon auf ihren Geräten liegt, bleibt dort. Das lässt sich nicht rückgängig machen.")
        case .notInAccount:
            button = String(localized: "Bereich löschen")
            confirm = String(localized: "Löschen")
            message = String(localized: "„\(name)“ ist nicht in deinem Konto. Von diesem Gerät werden endgültig gelöscht: \(contents). Das lässt sich nicht rückgängig machen.")
        case .signedOut:
            button = String(localized: "Bereich löschen")
            confirm = String(localized: "Löschen")
            message = String(localized: "Von diesem Gerät werden endgültig gelöscht: \(contents). Das lässt sich nicht rückgängig machen.")
        case .unknown:
            button = String(localized: "Von diesem Gerät löschen")
            confirm = String(localized: "Löschen")
            message = String(localized: "Ob „\(name)“ in deinem Konto liegt, lässt sich gerade nicht prüfen. Von diesem Gerät werden gelöscht: \(contents). Was nicht abgeglichen wurde, ist dann verloren. Im Konto ändert sich nichts.")
        }
    }
}

#if os(iOS)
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
                Label(isDeleting ? String(localized: "Wird gelöscht …") : text.button, systemImage: "trash")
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
#endif
