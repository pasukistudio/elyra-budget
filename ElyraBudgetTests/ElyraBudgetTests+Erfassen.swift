import Foundation
import Testing
@testable import ElyraBudget

@MainActor
struct ErfassenTests {
    private let suite = "ErfassenTests." + UUID().uuidString

    private var store: LastUsedBudget {
        LastUsedBudget(defaults: UserDefaults(suiteName: suite)!)
    }

    private func area(_ name: String) -> (BudgetGroup, [Budget]) {
        let group = BudgetGroup(name: name)
        let budgets = ["Essen", "Freizeit"].map { Budget(name: $0, group: group) }
        return (group, budgets)
    }

    @Test func theLastBudgetIsProposedPerArea() {
        let (home, homeBudgets) = area("Haushalt")
        let (club, clubBudgets) = area("Verein")
        let all = homeBudgets + clubBudgets
        #expect(store.budget(in: home, from: all) == nil)

        store.remember(homeBudgets[1], in: home)
        store.remember(clubBudgets[0], in: club)
        #expect(store.budget(in: home, from: all) === homeBudgets[1])
        #expect(store.budget(in: club, from: all) === clubBudgets[0])
        #expect(store.budget(in: nil, from: all) == nil)
    }

    @Test func noBudgetArchivedAndForeignBudgetsAreNotProposed() {
        let (home, homeBudgets) = area("Haushalt")
        store.remember(homeBudgets[0], in: home)

        homeBudgets[0].isArchived = true
        #expect(store.budget(in: home, from: homeBudgets) == nil)

        homeBudgets[0].isArchived = false
        store.remember(nil, in: home)
        #expect(store.budget(in: home, from: homeBudgets) == nil)

        let (_, foreign) = area("Verein")
        store.remember(foreign[0], in: home)
        #expect(store.budget(in: home, from: foreign) == nil)
    }

    @Test func quickAmountsAreWrittenInTheAreasCurrency() {
        let german = Locale(identifier: "de_DE")
        #expect(CaptureQuickAmount.values == [5, 10, 20, 50])
        #expect(CaptureQuickAmount.title(20, currencyCode: "EUR", locale: german) == "20\u{a0}€")
        #expect(CaptureQuickAmount.title(5, currencyCode: "USD", locale: Locale(identifier: "en_US")) == "$5")
    }
}
