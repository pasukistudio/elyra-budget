package de.pasukistudio.elyrabudget.data

import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import java.math.BigDecimal
import java.time.LocalDate
import java.time.YearMonth

/**
 * Beispielhaushalt wie `DemoData.swift` der iOS-App, nur für Debug-Builds und nur auf Anforderung
 * (`adb shell am start ... --ez demoData true`). Er ersetzt alle Daten auf dem Gerät. Mit `--ez demoPound true`
 * kommt ein zweiter Bereich „London“ in Pfund dazu, um einen Bereich mit anderer Währung anzusehen.
 */
object DemoData {
    /** Der Name des Pfund-Bereichs; ein Ortsname bleibt in jeder Sprache gleich. */
    const val POUND_AREA = "London"

    fun seed(repo: Repository, store: LocalStore, wholeMonth: Boolean = true, pound: Boolean = false) {
        store.clear()
        populate(repo, wholeMonth, pound)
    }

    /** Legt die Beispieldaten in einen leeren Speicher (auch für Tests auf der JVM). */
    fun populate(repo: Repository, wholeMonth: Boolean = true, pound: Boolean = false) {
        val now = LocalDate.now()
        val month = YearMonth.from(now)
        val today = if (wholeMonth) 31 else now.dayOfMonth

        fun date(day: Int, back: Long = 0): LocalDate {
            val start = month.minusMonths(back)
            val clamped = if (back == 0L) minOf(day, today) else day
            return start.atDay(1).plusDays((clamped - 1).toLong())
        }

        val home = repo.saveHousehold(null, Texts.s(R.string.data_demo_home), "house.fill", "#34C759", BigDecimal(2600))
        for (back in 0L..3L) repo.setMonthlyBudget(home, month.minusMonths(back), BigDecimal(2600))

        fun budget(name: String, icon: String, color: String, limit: Int): String {
            repo.saveBudget(null, home, name, icon, color, BigDecimal(limit), true)
            return repo.snapshot().budgets.first { it.householdId == home && it.name == name }.id
        }
        val living = budget(Texts.s(R.string.data_demo_housing), "house.fill", "#0F8B8D", 1100)
        val food = budget(Texts.s(R.string.data_demo_groceries), "cart.fill", "#34C759", 520)
        val mobility = budget(Texts.s(R.string.data_demo_mobility), "car.fill", "#FF9500", 240)
        val leisure = budget(Texts.s(R.string.data_demo_leisure), "gamecontroller.fill", "#AF52DE", 220)
        val dining = budget(Texts.s(R.string.data_demo_dining), "fork.knife", "#FF3B30", 160)

        fun spend(title: String, amount: String, day: Int, budget: String, back: Long = 0) =
            repo.saveTransaction(null, home, budget, title, BigDecimal(amount), date(day, back), "", TransactionType.EXPENSE)

        for (back in 0L..3L) {
            val extra = BigDecimal(back * 17)
            repo.saveTransaction(null, home, null, Texts.s(R.string.data_demo_salary), BigDecimal(2950), date(1, back), "", TransactionType.INCOME)
            spend(Texts.s(R.string.data_demo_rent), "890.00", 1, living, back)
            spend(Texts.s(R.string.data_demo_electricity), "78.00", 3, living, back)
            spend(Texts.s(R.string.data_demo_weekly_shop), (BigDecimal(86) + extra).toPlainString(), 5, food, back)
            spend(Texts.s(R.string.data_demo_fuel), "62.40", 8, mobility, back)
            spend(Texts.s(R.string.data_demo_drugstore), "23.95", 11, food, back)
            spend(Texts.s(R.string.data_demo_cinema), "26.00", 14, leisure, back)
            spend(Texts.s(R.string.data_demo_weekly_shop), (BigDecimal(104) - extra.divide(BigDecimal(2))).toPlainString(), 17, food, back)
            spend(Texts.s(R.string.data_demo_pizzeria), "48.50", 21, dining, back)
            spend(Texts.s(R.string.data_demo_train_ticket), "34.90", 24, mobility, back)
            spend(Texts.s(R.string.data_demo_market), "31.20", 27, food, back)
        }
        spend(Texts.s(R.string.data_demo_bakery), "8.60", 30, food)
        spend(Texts.s(R.string.data_demo_cafe), "12.80", 29, dining)

        fun fixed(title: String, amount: String, day: Int, budget: String, frequency: Frequency = Frequency.MONTHLY) {
            val anchor = date(day, 1).plusMonths(if (wholeMonth) 1 else 2)
            repo.saveFixedCost(null, home, budget, title, BigDecimal(amount), frequency, Schedule.FIXED_DAY, anchor, false, "")
        }
        fixed(Texts.s(R.string.data_demo_rent), "890.00", 1, living)
        fixed(Texts.s(R.string.data_demo_electricity), "78.00", 3, living)
        fixed(Texts.s(R.string.data_demo_internet), "39.99", 10, living)
        fixed(Texts.s(R.string.data_demo_mobile_plan), "19.99", 15, living)
        fixed(Texts.s(R.string.data_demo_streaming), "12.99", 18, leisure)
        fixed(Texts.s(R.string.data_demo_liability), "68.00", 12, living, Frequency.YEARLY)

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
        goal(Texts.s(R.string.data_demo_summer_trip), 2400, 200, listOf(400, 200, 250, 200))
        goal(Texts.s(R.string.data_demo_new_bike), 900, 100, listOf(150, 100, 100, 100))
        goal(Texts.s(R.string.data_demo_emergency_fund), 3000, 150, listOf(600, 450, 450, 450))

        if (pound) seedPound(repo, ::date, wholeMonth)
    }

    /** Ein zweiter Bereich in Pfund, mit Budgets, Buchungen und Fixkosten (wie `elyraBudget.demoData.pound` in iOS). */
    private fun seedPound(repo: Repository, date: (Int, Long) -> LocalDate, wholeMonth: Boolean) {
        val trip = repo.saveHousehold(null, POUND_AREA, "airplane", "#007AFF", BigDecimal(900), currency = "GBP")
        fun budget(name: String, icon: String, color: String, limit: Int): String {
            repo.saveBudget(null, trip, name, icon, color, BigDecimal(limit), true)
            return repo.snapshot().budgets.first { it.householdId == trip && it.name == name }.id
        }
        val hotel = budget(Texts.s(R.string.currencyui_demo_hotel), "bed.double.fill", "#AF52DE", 600)
        val food = budget(Texts.s(R.string.currencyui_demo_food), "fork.knife", "#FF9500", 300)
        fun spend(title: String, amount: String, day: Int, budget: String) =
            repo.saveTransaction(null, trip, budget, title, BigDecimal(amount), date(day, 0), "", TransactionType.EXPENSE)
        spend(Texts.s(R.string.currencyui_demo_hotel), "412.50", 3, hotel)
        spend(Texts.s(R.string.currencyui_demo_pub), "23.40", 4, food)
        spend(Texts.s(R.string.currencyui_demo_tube), "9.80", 5, food)
        val anchor = date(10, 1).plusMonths(if (wholeMonth) 1 else 2)
        repo.saveFixedCost(null, trip, food, Texts.s(R.string.currencyui_demo_oyster), BigDecimal("35.00"), Frequency.MONTHLY, Schedule.FIXED_DAY, anchor, false, "")
    }
}
