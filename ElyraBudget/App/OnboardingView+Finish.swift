import SwiftData
import SwiftUI
import os

extension OnboardingView {
    var cardBackground: Color {
        Color(uiColor: .secondarySystemGroupedBackground)
    }

    func finishOnboarding() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let profile = profiles.first ?? UserSettings(currencyRawValue: AppCurrency.regionDefault().rawValue)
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
                $0.name.localizedCaseInsensitiveCompare(String(localized: "Lebensmittel")) == .orderedSame
            }
            let existingExample = (targetGroup.transactions ?? []).contains {
                $0.title.localizedCaseInsensitiveCompare(String(localized: "Supermarkt")) == .orderedSame
            }
            if !existingExample {
                modelContext.insert(
                    Transaction(
                        title: String(localized: "Supermarkt"),
                        amount: 48.60,
                        date: .now,
                        note: String(localized: "Beispielbuchung zum Ausprobieren"),
                        budget: supermarketBudget,
                        group: targetGroup
                    )
                )
            }
        }

        let existingSavingsNames = Set((targetGroup.savingsGoals ?? []).map { $0.name.localizedLowercase })
        for example in Self.savingsExamples where selectedSavingsExamples.contains(example.id) {
            guard !existingSavingsNames.contains(example.title.localizedLowercase) else { continue }
            modelContext.insert(Self.savingsGoal(for: example, group: targetGroup))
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
            // Someone who just started needs no list of what changed.
            WhatsNew.markSeen()
            dismiss()
        } catch {
            modelContext.rollback()
            saveErrorMessage = UserFacingError.message(
                for: error,
                fallback: String(localized: "Die Daten konnten nicht gespeichert werden. Bitte versuche es noch einmal.")
            )
        }
    }

    static func savingsGoal(
        for example: StarterExample,
        group: BudgetGroup,
        now: Date = .now,
        calendar: Calendar = .autoupdatingCurrent
    ) -> SavingsGoal {
        // Automatic, as only such a goal has a rate. It starts next month, so
        // nothing is booked on the day of the setup, not even on a first.
        let nextMonth = calendar.dateInterval(of: .month, for: now)?.end ?? now
        // The midnight of that day, as the editor saves it: noon would be read
        // as the next day further east.
        let start = OccurrenceDay.start(of: nextMonth, calendar: calendar)
        let goal = SavingsGoal(
            name: example.title,
            type: .goal,
            targetAmount: example.id == "notgroschen" ? 3_000 : 1_200,
            contributionAmount: example.amount,
            frequency: .monthly,
            schedule: .firstDayOfMonth,
            anchorDate: start,
            automaticBooking: true,
            group: group
        )
        goal.iconName = example.iconName
        goal.iconColorHex = example.iconColorHex
        return goal
    }

    var monthlyBudgetAmount: Decimal? {
        AmountParser.parse(monthlyBudgetText)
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

        let created = BudgetGroup.personal()
        modelContext.insert(created)
        return created
    }
}
