import SwiftData
import SwiftUI
import os

extension OnboardingView {
    var cardBackground: Color {
        #if os(iOS)
        Color(uiColor: .secondarySystemGroupedBackground)
        #else
        Color(nsColor: .controlBackgroundColor)
        #endif
    }

    func finishOnboarding() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let profile = profiles.first ?? UserSettings()
        profile.name = trimmedName
        profile.updatedAt = .now
        if profiles.isEmpty {
            modelContext.insert(profile)
        }

        let targetGroup = group ?? fetchOrCreateDefaultGroup()
        if let monthlyBudgetAmount {
            targetGroup.standardMonthlyBudget = monthlyBudgetAmount
            targetGroup.updatedAt = .now
        }

        let existingNames = Set((targetGroup.budgets ?? []).map { $0.name.localizedLowercase })
        var availableBudgets = targetGroup.budgets ?? []
        for template in Self.templates where selectedTemplates.contains(template.id) {
            guard !existingNames.contains(template.name.localizedLowercase) else { continue }
            let budget = Budget(
                name: template.name,
                iconName: template.iconName,
                iconColorHex: template.iconColorHex,
                limit: template.limit,
                group: targetGroup
            )
            modelContext.insert(budget)
            availableBudgets.append(budget)
        }

        if includeExampleTransaction {
            let supermarketBudget = availableBudgets.first {
                $0.name.localizedCaseInsensitiveCompare("Lebensmittel") == .orderedSame
            }
            let existingExample = (targetGroup.transactions ?? []).contains {
                $0.title.localizedCaseInsensitiveCompare("Supermarkt") == .orderedSame
            }
            if !existingExample {
                modelContext.insert(
                    Transaction(
                        title: "Supermarkt",
                        amount: 48.60,
                        date: .now,
                        note: "Beispielbuchung zum Ausprobieren",
                        budget: supermarketBudget,
                        group: targetGroup
                    )
                )
            }
        }

        let existingSavingsNames = Set((targetGroup.savingsGoals ?? []).map { $0.name.localizedLowercase })
        for example in Self.savingsExamples where selectedSavingsExamples.contains(example.id) {
            guard !existingSavingsNames.contains(example.title.localizedLowercase) else { continue }
            let target: Decimal = example.id == "notgroschen" ? 3_000 : 1_200
            modelContext.insert(
                SavingsGoal(
                    name: example.title,
                    type: .goal,
                    targetAmount: target,
                    contributionAmount: example.amount,
                    frequency: .monthly,
                    anchorDate: .now,
                    group: targetGroup
                )
            )
        }

        let existingFixedCostNames = Set((targetGroup.fixedCosts ?? []).map { $0.title.localizedLowercase })
        for example in Self.fixedCostExamples where selectedFixedCostExamples.contains(example.id) {
            guard !existingFixedCostNames.contains(example.title.localizedLowercase) else { continue }
            modelContext.insert(
                FixedCost(
                    title: example.title,
                    amount: example.amount,
                    frequency: .monthly,
                    schedule: .firstDayOfMonth,
                    anchorDate: .now,
                    dayOfMonth: 1,
                    group: targetGroup
                )
            )
        }

        do {
            try modelContext.save()
            dismiss()
        } catch {
            modelContext.rollback()
            saveErrorMessage = error.localizedDescription
        }
    }

    var monthlyBudgetAmount: Decimal? {
        let normalized = monthlyBudgetText
            .replacingOccurrences(of: ".", with: "")
            .replacingOccurrences(of: ",", with: ".")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return Decimal(string: normalized, locale: Locale(identifier: "en_US"))
    }

    func fetchOrCreateDefaultGroup() -> BudgetGroup {
        do {
            if let existing = try modelContext.fetch(FetchDescriptor<BudgetGroup>())
                .first(where: { !$0.isArchived }) {
                return existing
            }
        } catch {
            AppLogger.persistence.error(
                "Standard-Budgetbereich konnte im Onboarding nicht geladen werden: \(error)"
            )
        }

        let created = BudgetGroup(name: "Persönlich", iconName: "person.fill")
        modelContext.insert(created)
        return created
    }
}
