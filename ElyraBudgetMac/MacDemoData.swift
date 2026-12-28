import Foundation
import SwiftData

/// Kleiner Beispielhaushalt für das Gerüst. Nichts davon ist echt.
@MainActor
enum MacDemoData {
    static func seed(_ context: ModelContext, now: Date = .now) {
        let calendar = Calendar.current
        let month = calendar.dateInterval(of: .month, for: now)!.start
        let today = calendar.component(.day, from: now)

        func date(_ day: Int, back: Int = 0) -> Date {
            let start = calendar.date(byAdding: .month, value: -back, to: month)!
            let clamped = back == 0 ? min(day, today) : day
            return calendar.date(byAdding: DateComponents(day: clamped - 1, hour: 12), to: start)!
        }

        context.insert(UserSettings(name: "Alex"))
        let home = BudgetGroup(
            name: "Haushalt", iconName: "house.fill", iconColorHex: "#34C759",
            standardMonthlyBudget: 2_600
        )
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
        for back in 0...2 {
            context.insert(Transaction(title: "Gehalt", amount: 2_950, date: date(1, back: back), type: .income, group: home))
            spend("Miete", "890.00", 1, living, back: back)
            spend("Strom", "78.00", 3, living, back: back)
            spend("Wocheneinkauf", "\(86 + back * 17)", 5, food, back: back)
            spend("Tanken", "62.40", 8, mobility, back: back)
            spend("Drogerie", "23.95", 11, food, back: back)
            spend("Kino", "26.00", 14, leisure, back: back)
            spend("Pizzeria", "48.50", 21, dining, back: back)
            spend("Bahnticket", "34.90", 24, mobility, back: back)
        }

        func fixed(_ title: String, _ amount: String, _ day: Int, _ budget: Budget) {
            let cost = FixedCost(
                title: title, amount: Decimal(string: amount)!, frequency: .monthly,
                anchorDate: calendar.date(byAdding: .month, value: 1, to: date(day, back: 1))!,
                dayOfMonth: day, automaticBooking: false, budget: budget, group: home
            )
            context.insert(cost)
            if title == "Miete" || title == "Strom" { link(cost) }
        }
        // Miete und Strom dieses Monats sind schon gebucht.
        func link(_ cost: FixedCost) {
            let title = cost.title
            let booked = (try? context.fetch(FetchDescriptor<Transaction>(predicate: #Predicate { $0.title == title }))) ?? []
            for transaction in booked where transaction.date.isInSameMonth(as: now, calendar: calendar) {
                transaction.fixedCostID = cost.id
                transaction.fixedCostOccurrenceDate = calendar.startOfDay(for: transaction.date)
                transaction.fixedCostBookingAutomatic = false
            }
        }
        fixed("Miete", "890.00", 1, living)
        fixed("Strom", "78.00", 3, living)
        fixed("Internet", "39.99", 10, living)
        fixed("Streaming", "12.99", 18, leisure)

        func goal(_ name: String, _ target: Decimal, _ monthly: Decimal, _ saved: [Decimal]) {
            let value = SavingsGoal(
                name: name, targetAmount: target,
                targetDate: calendar.date(byAdding: .month, value: 9, to: month),
                contributionAmount: monthly,
                anchorDate: date(1, back: 3),
                automaticBooking: false, group: home
            )
            context.insert(value)
            for (index, amount) in saved.enumerated() {
                context.insert(SavingsContribution(amount: amount, date: date(2, back: saved.count - 1 - index), goal: value))
            }
        }
        goal("Sommerurlaub", 2_400, 200, [400, 200, 250, 200])
        goal("Neues Fahrrad", 900, 100, [150, 100, 100, 100])

        try? context.save()
    }
}
