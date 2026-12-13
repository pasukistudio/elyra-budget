// Example household for App Store screenshots. Debug builds only.
#if DEBUG
import Foundation
import SwiftData
import os

@MainActor
enum DemoData {
    static let launchKey = "elyraBudget.demoData"

    /// Only ever fills an empty store, and the caller makes sure that store is
    /// the temporary one of a test run, never real data.
    static func seedIfRequested(_ context: ModelContext, now: Date = .now) {
        guard UserDefaults.standard.bool(forKey: launchKey) else { return }
        do {
            guard try context.fetchCount(FetchDescriptor<Transaction>()) == 0 else { return }
            try context.fetch(FetchDescriptor<BudgetGroup>()).forEach(context.delete)
            try context.fetch(FetchDescriptor<UserSettings>()).forEach(context.delete)
            try seed(context, now: now)
        } catch {
            AppLogger.persistence.error("Beispieldaten fehlgeschlagen: \(error)")
        }
    }

    private static func seed(_ context: ModelContext, now: Date) throws {
        let calendar = Calendar.current
        let month = calendar.dateInterval(of: .month, for: now)!.start
        // Store pictures show a whole month, also on its first day.
        let wholeMonth = UserDefaults.standard.bool(forKey: "elyraBudget.demoData.wholeMonth")
        let today = wholeMonth ? 31 : calendar.component(.day, from: now)

        /// A day of the month `back` months ago, never in the future.
        func date(_ day: Int, back: Int = 0) -> Date {
            let start = calendar.date(byAdding: .month, value: -back, to: month)!
            let clamped = back == 0 ? min(day, today) : day
            return calendar.date(byAdding: DateComponents(day: clamped - 1, hour: 12), to: start)!
        }

        let dark = UserDefaults.standard.bool(forKey: "elyraBudget.demoData.dark")
        context.insert(UserSettings(
            name: "Alex",
            appearanceRawValue: (dark ? AppAppearance.dark : .light).rawValue
        ))
        let home = BudgetGroup(name: "Haushalt", iconName: "house.fill", iconColorHex: "#34C759", standardMonthlyBudget: 2_600)
        context.insert(home)
        for back in 0...3 {
            context.insert(BudgetGroupMonthlyAllocation(monthStart: date(1, back: back), amount: 2_600, group: home))
        }

        func budget(_ name: String, _ icon: String, _ color: String, _ limit: Decimal, _ order: Int) -> Budget {
            let value = Budget(name: name, iconName: icon, iconColorHex: color, limit: limit, group: home, sortOrder: order)
            context.insert(value)
            return value
        }
        let living = budget("Wohnen", "house.fill", "#0F8B8D", 1_100, 0)
        let food = budget("Lebensmittel", "cart.fill", "#34C759", 520, 1)
        let mobility = budget("Mobilität", "car.fill", "#FF9500", 240, 2)
        let leisure = budget("Freizeit", "gamecontroller.fill", "#AF52DE", 220, 3)
        let dining = budget("Essen gehen", "fork.knife", "#FF3B30", 160, 4)

        func spend(_ title: String, _ amount: String, _ day: Int, _ budget: Budget, back: Int = 0) {
            context.insert(Transaction(
                title: title, amount: Decimal(string: amount)!, date: date(day, back: back),
                budget: budget, group: home
            ))
        }
        for back in 0...3 {
            let extra = Decimal(back * 17)
            context.insert(Transaction(title: "Gehalt", amount: 2_950, date: date(1, back: back), type: .income, group: home))
            spend("Miete", "890.00", 1, living, back: back)
            spend("Strom", "78.00", 3, living, back: back)
            spend("Wocheneinkauf", "\(Decimal(86) + extra)", 5, food, back: back)
            spend("Tanken", "62.40", 8, mobility, back: back)
            spend("Drogerie", "23.95", 11, food, back: back)
            spend("Kino", "26.00", 14, leisure, back: back)
            spend("Wocheneinkauf", "\(Decimal(104) - extra / 2)", 17, food, back: back)
            spend("Pizzeria", "48.50", 21, dining, back: back)
            spend("Bahnticket", "34.90", 24, mobility, back: back)
            spend("Wochenmarkt", "31.20", 27, food, back: back)
        }
        spend("Bäckerei", "8.60", 30, food)
        spend("Café", "12.80", 29, dining)

        func fixed(_ title: String, _ amount: String, _ day: Int, _ budget: Budget, _ frequency: FixedCostFrequency = .monthly) {
            context.insert(FixedCost(
                title: title, amount: Decimal(string: amount)!, frequency: frequency,
                // Next month, so nothing shows up as overdue. The store
                // pictures want something coming up this month.
                anchorDate: calendar.date(byAdding: .month, value: wholeMonth ? 1 : 2, to: date(day, back: 1))!,
                dayOfMonth: day, automaticBooking: false, budget: budget, group: home
            ))
        }
        fixed("Miete", "890.00", 1, living)
        fixed("Strom", "78.00", 3, living)
        fixed("Internet", "39.99", 10, living)
        fixed("Handyvertrag", "19.99", 15, living)
        fixed("Streaming", "12.99", 18, leisure)
        fixed("Haftpflicht", "68.00", 12, living, .yearly)

        func goal(_ name: String, _ target: Decimal, _ monthly: Decimal, _ saved: [Decimal]) {
            let value = SavingsGoal(
                name: name, targetAmount: target,
                targetDate: calendar.date(byAdding: .month, value: 9, to: month),
                contributionAmount: monthly, anchorDate: date(1, back: 3), group: home
            )
            context.insert(value)
            for (index, amount) in saved.enumerated() {
                context.insert(SavingsContribution(amount: amount, date: date(2, back: saved.count - 1 - index), goal: value))
            }
        }
        goal("Sommerurlaub", 2_400, 200, [400, 200, 250, 200])
        goal("Neues Fahrrad", 900, 100, [150, 100, 100, 100])
        goal("Notgroschen", 3_000, 150, [600, 450, 450, 450])

        // A second area in pounds, to look at areas with another currency.
        if UserDefaults.standard.bool(forKey: "elyraBudget.demoData.pound") {
            let trip = BudgetGroup(
                name: "London", iconName: "airplane", iconColorHex: "#007AFF", sortOrder: 1,
                standardMonthlyBudget: 900, currencyRawValue: "GBP"
            )
            context.insert(trip)
            let hotel = Budget(name: "Hotel", iconName: "bed.double.fill", iconColorHex: "#AF52DE", limit: 600, group: trip, sortOrder: 0)
            let food = Budget(name: "Essen", iconName: "fork.knife", iconColorHex: "#FF9500", limit: 300, group: trip, sortOrder: 1)
            context.insert(hotel)
            context.insert(food)
            context.insert(Transaction(title: "Hotel", amount: Decimal(string: "412.50")!, date: date(3), budget: hotel, group: trip))
            context.insert(Transaction(title: "Pub", amount: Decimal(string: "23.40")!, date: date(4), budget: food, group: trip))
            context.insert(Transaction(title: "Tube", amount: Decimal(string: "9.80")!, date: date(5), budget: food, group: trip))
            context.insert(FixedCost(
                title: "Oyster Card", amount: Decimal(string: "35.00")!, frequency: .monthly,
                anchorDate: calendar.date(byAdding: .month, value: 1, to: date(10, back: 1))!,
                dayOfMonth: 10, automaticBooking: false, budget: food, group: trip
            ))
        }

        try context.save()
    }
}
#endif
