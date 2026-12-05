package de.pasukistudio.elyrabudget.data

import java.math.BigDecimal
import java.time.LocalDate
import java.time.YearMonth

/**
 * Beispielhaushalt wie `DemoData.swift` der iOS-App, nur für Debug-Builds und nur auf Anforderung
 * (`adb shell am start ... --ez demoData true`). Er ersetzt alle Daten auf dem Gerät.
 */
object DemoData {
    fun seed(repo: Repository, store: LocalStore, wholeMonth: Boolean = true) {
        store.clear()
        val now = LocalDate.now()
        val month = YearMonth.from(now)
        val today = if (wholeMonth) 31 else now.dayOfMonth

        fun date(day: Int, back: Long = 0): LocalDate {
            val start = month.minusMonths(back)
            val clamped = if (back == 0L) minOf(day, today) else day
            return start.atDay(1).plusDays((clamped - 1).toLong())
        }

        val home = repo.saveHousehold(null, "Haushalt", "house.fill", "#34C759", BigDecimal(2600))
        for (back in 0L..3L) repo.setMonthlyBudget(home, month.minusMonths(back), BigDecimal(2600))

        fun budget(name: String, icon: String, color: String, limit: Int): String {
            repo.saveBudget(null, home, name, icon, color, BigDecimal(limit), false)
            return repo.snapshot().budgets.first { it.householdId == home && it.name == name }.id
        }
        val living = budget("Wohnen", "house.fill", "#0F8B8D", 1100)
        val food = budget("Lebensmittel", "cart.fill", "#34C759", 520)
        val mobility = budget("Mobilität", "car.fill", "#FF9500", 240)
        val leisure = budget("Freizeit", "gamecontroller.fill", "#AF52DE", 220)
        val dining = budget("Essen gehen", "fork.knife", "#FF3B30", 160)

        fun spend(title: String, amount: String, day: Int, budget: String, back: Long = 0) =
            repo.saveTransaction(null, home, budget, title, BigDecimal(amount), date(day, back), "", TransactionType.EXPENSE)

        for (back in 0L..3L) {
            val extra = BigDecimal(back * 17)
            repo.saveTransaction(null, home, null, "Gehalt", BigDecimal(2950), date(1, back), "", TransactionType.INCOME)
            spend("Miete", "890.00", 1, living, back)
            spend("Strom", "78.00", 3, living, back)
            spend("Wocheneinkauf", (BigDecimal(86) + extra).toPlainString(), 5, food, back)
            spend("Tanken", "62.40", 8, mobility, back)
            spend("Drogerie", "23.95", 11, food, back)
            spend("Kino", "26.00", 14, leisure, back)
            spend("Wocheneinkauf", (BigDecimal(104) - extra.divide(BigDecimal(2))).toPlainString(), 17, food, back)
            spend("Pizzeria", "48.50", 21, dining, back)
            spend("Bahnticket", "34.90", 24, mobility, back)
            spend("Wochenmarkt", "31.20", 27, food, back)
        }
        spend("Bäckerei", "8.60", 30, food)
        spend("Café", "12.80", 29, dining)

        fun fixed(title: String, amount: String, day: Int, budget: String, frequency: Frequency = Frequency.MONTHLY) {
            val anchor = date(day, 1).plusMonths(if (wholeMonth) 1 else 2)
            repo.saveFixedCost(null, home, budget, title, BigDecimal(amount), frequency, Schedule.FIXED_DAY, anchor, false, "")
        }
        fixed("Miete", "890.00", 1, living)
        fixed("Strom", "78.00", 3, living)
        fixed("Internet", "39.99", 10, living)
        fixed("Handyvertrag", "19.99", 15, living)
        fixed("Streaming", "12.99", 18, leisure)
        fixed("Haftpflicht", "68.00", 12, living, Frequency.YEARLY)

        fun goal(name: String, target: Int, monthly: Int, saved: List<Int>) {
            repo.saveGoal(
                null, home, name, false, BigDecimal(target), month.plusMonths(9).atDay(1), BigDecimal(monthly),
                "banknote", "#34C759", false, date(1, 3), Frequency.MONTHLY, Schedule.FIXED_DAY,
            )
            val created = repo.snapshot().goals.first { it.householdId == home && it.name == name }
            saved.forEachIndexed { index, amount ->
                repo.addContribution(created, BigDecimal(amount), date(2, (saved.size - 1 - index).toLong()), "", booking = false)
            }
        }
        goal("Sommerurlaub", 2400, 200, listOf(400, 200, 250, 200))
        goal("Neues Fahrrad", 900, 100, listOf(150, 100, 100, 100))
        goal("Notgroschen", 3000, 150, listOf(600, 450, 450, 450))
    }
}
