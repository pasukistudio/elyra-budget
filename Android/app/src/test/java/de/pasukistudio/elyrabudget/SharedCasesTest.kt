package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.DeterministicId
import de.pasukistudio.elyrabudget.data.F
import de.pasukistudio.elyrabudget.data.FixedCost
import de.pasukistudio.elyrabudget.data.Frequency
import de.pasukistudio.elyrabudget.data.Goal
import de.pasukistudio.elyrabudget.data.InstallmentSchedule
import de.pasukistudio.elyrabudget.data.Contribution
import de.pasukistudio.elyrabudget.data.OccurrenceDay
import de.pasukistudio.elyrabudget.data.Repository
import de.pasukistudio.elyrabudget.data.Schedule
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.Tx
import de.pasukistudio.elyrabudget.data.TransactionType
import de.pasukistudio.elyrabudget.data.dec
import de.pasukistudio.elyrabudget.data.id
import de.pasukistudio.elyrabudget.data.saveAreaOptions
import de.pasukistudio.elyrabudget.data.str
import de.pasukistudio.elyrabudget.notify.SavingsForecast
import java.io.File
import java.math.BigDecimal
import java.time.Instant
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.ZoneId
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Die gemeinsamen Testfälle aus `shared-tests/` (von der iOS-App geschrieben, iOS ist das Zielbild).
 * Fälle mit `knownIssue` zeigen das heutige iOS-Verhalten einer Regel, die so bleibt; Android muss
 * dasselbe rechnen, und der Test hält es ausdrücklich fest.
 */
class SharedCasesTest {
    private class Case(val name: String, val input: JsonObject, val expected: JsonElement, val knownIssue: String?)

    private val directory: File by lazy {
        var dir: File? = File(System.getProperty("user.dir")).absoluteFile
        while (dir != null && !File(dir, "shared-tests").isDirectory) dir = dir.parentFile
        (dir ?: error("shared-tests/ nicht gefunden")).resolve("shared-tests")
    }

    private fun load(file: String): List<Case> {
        val root = Json.parseToJsonElement(directory.resolve("$file.json").readText()).jsonObject
        // Eine neue Version heißt neues Format: erst den Test anpassen, dann lesen.
        assertEquals("shared-tests/$file.json: version", 1, root.getValue("version").jsonPrimitive.int)
        val cases = root.getValue("cases").jsonArray
        assertTrue("shared-tests/$file.json ist leer", cases.isNotEmpty())
        return cases.map {
            val o = it.jsonObject
            Case(o.getValue("name").jsonPrimitive.content, o.getValue("input").jsonObject, o.getValue("expected"), o["knownIssue"]?.jsonPrimitive?.content)
        }
    }

    private fun JsonObject.text(key: String): String? = this[key]?.takeIf { it !is JsonNull }?.jsonPrimitive?.content
    private fun JsonObject.texts(key: String): List<String> = (this[key] as? JsonArray)?.map { it.jsonPrimitive.content } ?: emptyList()
    private fun day(text: String) = LocalDate.parse(text)
    private fun amountText(value: BigDecimal?) = value?.stripTrailingZeros()?.toPlainString()

    private fun assertAmount(label: String, expected: JsonElement?, actual: BigDecimal?) {
        val want = expected?.takeIf { it !is JsonNull }?.jsonPrimitive?.content
        if (want == null) assertEquals(label, null, actual?.let { amountText(it) })
        else assertEquals(label, 0, BigDecimal(want).compareTo(actual ?: BigDecimal("-999")))
    }

    @Test
    fun everySharedFileHasATest() {
        val covered = setOf("booking-scenarios", "daily-budget", "fixed-costs", "installments", "occurrence-markers", "roundup", "roundup-fixed-costs", "roundup-ids", "savings")
        val files = directory.listFiles { file -> file.extension == "json" }.orEmpty().map { it.nameWithoutExtension }.toSet()
        assertTrue(files.isNotEmpty())
        assertEquals(emptySet<String>(), files - covered)
    }

    // MARK: Ratenzahlung

    @Test
    fun installments() {
        for (case in load("installments")) {
            val input = case.input
            val total = BigDecimal(input.text("total")!!)
            val rate = input.text("rate")?.let(::BigDecimal) ?: InstallmentSchedule.rate(total, input.text("count")!!.toInt())
            val anchor = input.anchorDay("anchor")!!
            val cost = FixedCost(
                id = "plan", householdId = "h", budgetId = null, title = "Rate", amount = rate,
                frequency = Frequency.MONTHLY, schedule = Schedule.FIXED_DAY, anchorDate = anchor, effectiveDate = anchor,
                dayOfMonth = input.text("dayOfMonth")!!.toInt(), automatic = true,
                isPaused = input["paused"]?.jsonPrimitive?.boolean == true,
                pauseUntil = input.text("pauseUntil")?.let(::day), note = "",
                skipped = input.texts("skipped").joinToString(","), installmentTotal = total,
                paidBeforeAmount = BigDecimal(input.text("paidBeforeAmount") ?: "0"),
                paidBeforeCount = input.text("paidBeforeCount")?.toInt() ?: 0,
            )
            val bookings = (input["bookings"] as? JsonArray).orEmpty().mapIndexed { index, element ->
                val booking = element.jsonObject
                Tx.of(
                    mapOf(
                        "id" to JsonPrimitive("t$index"), "household_id" to JsonPrimitive("h"),
                        "fixed_cost_id" to JsonPrimitive("plan"),
                        "fixed_cost_occurrence_date" to F.s(booking.text("occurrence")),
                        "amount" to JsonPrimitive(booking.text("amount")!!),
                        "type" to JsonPrimitive(booking.text("type") ?: "expense"),
                    ),
                )
            }
            val plan = InstallmentSchedule.of(cost, bookings)!!
            val want = case.expected.jsonObject
            assertAmount("${case.name} Rate", want["rate"], rate)
            assertAmount("${case.name} offen", want["open"], plan.open)
            assertAmount("${case.name} zu viel", want["overpaid"], plan.overpaid)
            assertEquals("${case.name} bezahlte Raten", want.text("paidCount")!!.toInt(), plan.paidCount)
            assertEquals("${case.name} Raten insgesamt", want.text("totalCount")?.toInt(), plan.totalCount)
            assertEquals("${case.name} Ende", want.text("end")?.let(::day), plan.endDate)
            val upcoming = want.getValue("upcoming").jsonArray.map { it.jsonObject }
            assertEquals("${case.name} Termine", upcoming.map { day(it.text("date")!!) }, plan.upcoming.map { it.date })
            upcoming.zip(plan.upcoming).forEach { (w, got) -> assertAmount("${case.name} ${got.date}", w["amount"], got.amount) }
        }
    }

    /**
     * Ein Anker liegt auf iOS als Mitternacht der Zone, in der er gesetzt wurde (`anchorZone`). Android liest
     * daraus in `zone` den Kalendertag, so wie beim Abgleich.
     */
    private fun JsonObject.anchorDay(key: String): LocalDate? = text(key)?.let {
        val zone = ZoneId.of(text("zone") ?: "UTC")
        val anchorZone = ZoneId.of(text("anchorZone") ?: text("zone") ?: "UTC")
        OccurrenceDay.of(day(it).atStartOfDay(anchorZone).toInstant(), zone)
    }

    // MARK: Rücklagen-IDs

    @Test
    fun roundUpContributionIds() {
        for (case in load("roundup-ids")) {
            val want = case.expected.jsonObject.text("contributionID")!!
            val got = DeterministicId.roundUpContribution(case.input.text("transactionID")!!).uppercase()
            assertEquals(case.name, want, got)
        }
    }

    // MARK: Aufrunden

    @Test
    fun roundUp() {
        for (case in load("roundup")) {
            val store = MemoryStore()
            val repo = Repository(store) { ZoneId.of("Europe/Berlin") }
            repo.ensureDefaultHousehold()
            val household = store.all(Table.HOUSEHOLDS).single().id()
            if (case.input["roundUpEnabled"]?.jsonPrimitive?.boolean == true) repo.saveAreaOptions(household, 70, 100, true)
            val expected = case.expected.jsonArray
            var existing: Tx? = null
            for ((index, step) in case.input.getValue("steps").jsonArray.withIndex()) {
                val s = step.jsonObject
                val type = TransactionType.from(s.text("type"))
                val update = s.text("action") == "update" && existing != null
                repo.saveTransaction(
                    if (update) existing else null, household, null, "Einkauf", BigDecimal(s.text("amount")!!),
                    LocalDate.of(2026, 9, 21), "", type,
                )
                val row = store.all(Table.TRANSACTIONS).single()
                existing = Tx.of(row)
                val contribution = row.str("round_up_contribution_id")?.let { store.get(Table.CONTRIBUTIONS, it) }
                val want = expected[index].jsonObject
                val label = "${case.name} Schritt ${index + 1}"
                assertAmount("$label Betrag", want["amount"], row.dec("amount"))
                assertAmount("$label Original", want["original"], row.dec("round_up_original_amount"))
                assertAmount("$label Rücklage", want["contribution"], contribution?.dec("amount"))
            }
        }
    }

    @Test
    fun roundUpFixedCosts() {
        for (case in load("roundup-fixed-costs")) {
            val store = MemoryStore()
            val repo = Repository(store) { ZoneId.of("Europe/Berlin") }
            repo.ensureDefaultHousehold()
            val household = store.all(Table.HOUSEHOLDS).single().id()
            val booked = LocalDate.of(2026, 9, 21)
            for (step in case.input.getValue("steps").jsonArray) {
                val s = step.jsonObject
                when (s.text("action")) {
                    "create" -> repo.saveTransaction(null, household, null, "Einkauf", BigDecimal(s.text("amount")!!), booked, "", TransactionType.EXPENSE)
                    "enableRoundUp" -> repo.saveAreaOptions(household, 70, 100, true)
                    "bookFixedCost" -> {
                        val automatic = s["automatic"]?.jsonPrimitive?.boolean == true
                        repo.saveFixedCost(
                            null, household, null, "Fixkost", BigDecimal(s.text("amount")!!), Frequency.MONTHLY, Schedule.FIXED_DAY,
                            booked, automatic, "",
                        )
                        if (automatic) repo.processAutomaticBookings(booked)
                        else repo.bookFixedCostNow(FixedCost.of(store.all(Table.FIXED_COSTS).single()), booked)
                    }
                    "import" -> repo.importTransactions(
                        listOf(
                            de.pasukistudio.elyrabudget.data.ImportedTransaction(
                                household, null, "Import", BigDecimal(s.text("amount")!!), booked.atStartOfDay(ZoneId.of("Europe/Berlin")).toInstant(), "", TransactionType.EXPENSE,
                            ),
                        ),
                    )
                    "legacyRoundedFixedCost" -> {
                        // Bestand aus früheren Versionen: Fixkosten-Buchung gerundet, mit Einzahlung in die Rücklage.
                        repo.saveFixedCost(
                            null, household, null, "Fixkost", BigDecimal(s.text("amount")!!), Frequency.MONTHLY, Schedule.FIXED_DAY,
                            booked, false, "",
                        )
                        repo.bookFixedCostNow(FixedCost.of(store.all(Table.FIXED_COSTS).single()), booked)
                        // Das Einschalten legt die Rücklage meist schon an; sonst hier.
                        if (store.all(Table.SAVINGS_GOALS).none { it.str("type") == "reserve" }) {
                            repo.saveGoal(
                                null, household, "Aufrundungs-Rücklage", true, null, null, BigDecimal.ZERO, "banknote", "#34C759",
                                false, booked, Frequency.MONTHLY, Schedule.FIXED_DAY,
                            )
                        }
                        val reserve = store.all(Table.SAVINGS_GOALS).first { it.str("type") == "reserve" }.id()
                        val booking = store.all(Table.TRANSACTIONS).first { it.str("title") == "Fixkost" }
                        val contribution = "00000000-0000-4000-8000-000000000001"
                        val original = BigDecimal(s.text("amount")!!)
                        store.put(
                            Table.CONTRIBUTIONS,
                            Table.CONTRIBUTIONS.columns.associateWith<String, kotlinx.serialization.json.JsonElement> { F.nul } + mapOf(
                                "id" to F.s(contribution), "household_id" to F.s(household), "savings_goal_id" to F.s(reserve),
                                "amount" to F.n(original.setScale(0, java.math.RoundingMode.UP) - original),
                                "booked_at" to (booking["booked_at"] ?: F.nul), "note" to F.s("Aufrundung für Fixkost"),
                                "automatic" to F.b(true), "transaction_id" to F.s(booking.id()),
                            ),
                        )
                        store.put(
                            Table.TRANSACTIONS,
                            booking + ("amount" to F.n(original.setScale(0, java.math.RoundingMode.UP))) +
                                ("round_up_original_amount" to F.n(original)) + ("round_up_contribution_id" to F.s(contribution)),
                        )
                    }
                    "startup" -> repo.runAutomations()
                    else -> error("Unbekannter Schritt ${s.text("action")}")
                }
            }
            val expected = case.expected.jsonArray
            for (want in expected) {
                val w = want.jsonObject
                val row = store.all(Table.TRANSACTIONS).first { it.str("title") == w.text("title") }
                val label = "${case.name} ${w.text("title")}"
                assertAmount("$label Betrag", w["amount"], row.dec("amount"))
                assertAmount("$label Original", w["original"], row.dec("round_up_original_amount"))
                val contribution = row.str("round_up_contribution_id")?.let { store.get(Table.CONTRIBUTIONS, it) }
                assertAmount("$label Rücklage", w["contribution"], contribution?.dec("amount"))
            }
        }
    }

    // MARK: Fixkosten

    @Test
    fun fixedCosts() {
        for (case in load("fixed-costs")) {
            val i = case.input
            val cost = FixedCost(
                "c", "h", null, "Test", BigDecimal.TEN, Frequency.from(i.text("frequency")), Schedule.from(i.text("schedule")),
                i.anchorDay("anchor")!!, i.anchorDay("effective"), i["dayOfMonth"]?.jsonPrimitive?.int ?: 1, false,
                i["paused"]?.jsonPrimitive?.boolean == true, i.text("pauseUntil")?.let(::day), "", i.texts("skipped").sorted().joinToString(","),
            )
            val through = day(i.text("through")!!)
            val occurrences = cost.occurrences(through, i.text("from")?.let(::day))
            val want = case.expected.jsonObject
            assertEquals("${case.name} Termine", want.texts("occurrences"), occurrences.map { it.toString() })
            if (i.containsKey("booked")) {
                val booked = i.texts("booked").map(::day).toSet()
                assertEquals("${case.name} offen", want.texts("pending"), cost.occurrences(through).filter { it !in booked }.map { it.toString() })
                assertEquals("${case.name} nächster offener", want.text("nextOpen"), cost.nextOpenDue(booked)?.toString())
            }
        }
    }

    // MARK: Sparen

    @Test
    fun savings() {
        for (case in load("savings")) {
            val i = case.input
            val zone = ZoneId.of(i.text("zone") ?: "UTC")
            if (i.text("kind") == "forecast") forecast(case, zone) else autoBooking(case, zone)
        }
    }

    private fun autoBooking(case: Case, zone: ZoneId) {
        val i = case.input
        val store = MemoryStore()
        val repo = Repository(store) { zone }
        repo.ensureDefaultHousehold()
        val household = store.all(Table.HOUSEHOLDS).single().id()
        val target = i.text("target")?.let { BigDecimal(it) }
        // Erst von Hand anlegen, damit das Speichern nicht schon bucht; dann den Plan einschalten.
        repo.saveGoal(
            null, household, "Ziel", target == null, target, null, BigDecimal(i.text("contribution")!!), "banknote", "#34C759",
            false, i.anchorDay("anchor")!!, Frequency.from(i.text("frequency")), Schedule.FIXED_DAY,
        )
        val goalRow = store.all(Table.SAVINGS_GOALS).single()
        store.put(
            Table.SAVINGS_GOALS,
            goalRow + ("automatic_booking" to F.b(true)) + ("day_of_month" to F.i(i["dayOfMonth"]!!.jsonPrimitive.int)) +
                ("skipped_occurrences" to F.s(i.texts("skipped").sorted().joinToString(","))),
        )
        val goal = repo.snapshot().goals.single()
        for (entry in i["saved"]?.jsonArray.orEmpty()) {
            repo.addContribution(goal, BigDecimal(entry.jsonObject.text("amount")!!), day(entry.jsonObject.text("date")!!), "")
        }
        repo.processAutomaticBookings(day(i.text("today")!!))
        val booked = store.all(Table.TRANSACTIONS).mapNotNull { row ->
            row.str("savings_goal_occurrence_date")?.let { it to row.dec("amount")!! }
        }.sortedBy { it.first }
        val want = case.expected.jsonArray
        assertEquals("${case.name} Anzahl", want.size, booked.size)
        for ((index, entry) in want.withIndex()) {
            assertEquals("${case.name} Tag", entry.jsonObject.text("date"), booked[index].first.take(10))
            assertAmount("${case.name} Betrag", entry.jsonObject["amount"], booked[index].second)
        }
    }

    private fun forecast(case: Case, zone: ZoneId) {
        val i = case.input
        val automatic = i["automatic"]?.jsonPrimitive?.boolean == true
        val contributions = i["contributions"]?.jsonArray.orEmpty().mapIndexed { n, entry ->
            Contribution(
                "k$n", "h", "g", BigDecimal(entry.jsonObject.text("amount")!!),
                day(entry.jsonObject.text("date")!!).atStartOfDay(zone).toInstant(), "", entry.jsonObject.text("occurrence") != null,
            )
        }
        val booked = i["contributions"]?.jsonArray.orEmpty().mapNotNull { it.jsonObject.text("occurrence")?.let(::day) }.toSet()
        val goal = Goal(
            "g", "h", null, null, "Ziel", false, i.text("target")?.let { BigDecimal(it) }, i.text("targetDate")?.let(::day),
            BigDecimal(i.text("contribution") ?: "0"), automatic, Frequency.from(i.text("frequency")), i.anchorDay("anchor")!!, "banknote", "#34C759",
            0, false, contributions, Schedule.FIXED_DAY, i["dayOfMonth"]?.jsonPrimitive?.int ?: 1, i.texts("skipped").sorted().joinToString(","),
        )
        val result = SavingsForecast.calculate(goal, day(i.text("asOf")!!), zone, booked)
        val want = case.expected.jsonObject
        assertEquals("${case.name} Abschluss", want.text("completion"), result.estimatedCompletionDate?.toString())
        assertEquals("${case.name} im Plan", want["onTrack"]?.takeIf { it !is JsonNull }?.jsonPrimitive?.boolean, result.isOnTrack)
        assertEquals("${case.name} Erklärung", want["hasExplanation"]!!.jsonPrimitive.boolean, result.explanation != null)
    }

    // MARK: Abläufe

    @Test
    fun bookingScenarios() {
        for (case in load("booking-scenarios")) {
            val scenario = Scenario()
            for (step in case.input.getValue("steps").jsonArray) scenario.run(step.jsonObject)
            var want = case.expected.jsonObject
            want["movedBookingKeptID"]?.let { kept ->
                assertEquals("${case.name}: ID der verschobenen Buchung", kept.jsonPrimitive.boolean, scenario.movedBookingKeptId())
                want = JsonObject(want - "movedBookingKeptID")
            }
            assertEquals(case.name, canonical(want), canonical(scenario.state()))
        }
    }

    /** Beträge als Zahl vergleichen, Reihenfolge der Schlüssel egal. */
    private fun canonical(value: JsonElement): Any? = when (value) {
        is JsonNull -> null
        is JsonObject -> value.mapValues { canonical(it.value) }.toSortedMap()
        is JsonArray -> value.map(::canonical)
        is JsonPrimitive -> value.content.toBigDecimalOrNull()?.stripTrailingZeros()?.toPlainString() ?: value.content
    }

    private inner class Scenario {
        private val zone = ZoneId.systemDefault()
        private val store = MemoryStore()
        private val repo = Repository(store) { zone }
        private val areas: Map<String, String> = listOf("A", "B").associateWith {
            repo.saveHousehold(null, it, "house.fill", "#34C759", BigDecimal.ZERO)
        }
        private var moved: Pair<String, String>? = null

        private fun day(monthsAgo: Int): LocalDate = LocalDate.now(zone).withDayOfMonth(1).minusMonths(monthsAgo.toLong())
        private fun monthsAgo(date: LocalDate) =
            java.time.temporal.ChronoUnit.MONTHS.between(date.withDayOfMonth(1), day(0)).toInt()
        private fun areaName(id: String) = areas.entries.first { it.value.equals(id, ignoreCase = true) }.key
        private fun transactions() = repo.snapshot().transactions
        private fun booking(title: String, ago: Int?) = transactions().first { it.title == title && (ago == null || monthsAgo(it.date) == ago) }
        private fun cost(title: String) = repo.snapshot().fixedCosts.first { it.title == title }
        private fun goal(name: String) = repo.snapshot().goals.first { it.name == name }

        fun run(s: JsonObject) {
            val title = s.text("title").orEmpty()
            val name = s.text("name").orEmpty()
            val ago = s["monthsAgo"]?.jsonPrimitive?.int
            val area = areas.getValue(s.text("area") ?: "A")
            val amount = s.text("amount")?.let { BigDecimal(it) }
            val automatic = s["automatic"]?.jsonPrimitive?.boolean
            when (s.text("action")) {
                "enableRoundUp" -> repo.saveAreaOptions(area, 70, 100, true)
                "disableRoundUp" -> repo.saveAreaOptions(area, 70, 100, false)
                "addTransaction" -> repo.saveTransaction(null, area, null, title, amount!!, day(ago ?: 0), "", TransactionType.EXPENSE)
                "editTransaction" -> {
                    val old = booking(title, ago)
                    val target = s.text("area")?.let { areas.getValue(it) } ?: old.householdId
                    val newTitle = s.text("newTitle") ?: old.title
                    if (target != old.householdId) moved = newTitle to old.id
                    repo.saveTransaction(
                        old, target, null, newTitle, amount ?: old.amount, old.date, old.note,
                        s.text("type")?.let(TransactionType::from) ?: old.type,
                    )
                }
                "deleteTransaction" -> repo.deleteTransaction(booking(title, ago).id)
                "addFixedCost" -> repo.saveFixedCost(
                    null, area, null, title, amount!!, if (s.text("frequency") == "yearly") Frequency.YEARLY else Frequency.MONTHLY,
                    Schedule.FIXED_DAY, day(ago!!), automatic == true, "",
                )
                "editFixedCost" -> {
                    val old = cost(title)
                    repo.saveFixedCost(
                        old, old.householdId, null, old.title, amount ?: old.amount, old.frequency, old.schedule,
                        old.anchorDate, automatic ?: old.automatic, old.note,
                    )
                }
                "bookDue" -> repo.bookFixedCostNow(cost(title), day(ago!!))
                "runAutomatic" -> repo.processAutomaticBookings()
                "addGoal" -> repo.saveGoal(
                    null, area, name, false, BigDecimal(s.text("target")!!), null, BigDecimal.ZERO, "banknote", "#34C759",
                    false, day(3), Frequency.MONTHLY, Schedule.FIXED_DAY, fixedCostId = s.text("covers")?.let { cost(it).id },
                )
                "deposit" -> repo.addContribution(goal(name), amount!!, day(ago!!), "")
                "deleteGoal" -> repo.deleteGoal(goal(name).id)
                else -> error("Unbekannter Schritt ${s.text("action")}")
            }
        }

        fun movedBookingKeptId(): Boolean = moved!!.let { (title, id) -> booking(title, null).id == id }

        fun state(): JsonObject {
            val snapshot = repo.snapshot()
            val contributions = store.all(Table.CONTRIBUTIONS)
            fun amountJson(value: BigDecimal?): JsonElement = value?.let { JsonPrimitive(it.toPlainString()) } ?: JsonNull
            val bookings = snapshot.transactions.sortedWith(compareBy({ it.title }, { monthsAgo(it.date) })).map { t ->
                val roundUp = t.roundUpContributionId?.let { store.get(Table.CONTRIBUTIONS, it.lowercase()) }
                JsonObject(
                    mapOf(
                        "title" to JsonPrimitive(t.title), "area" to JsonPrimitive(areaName(t.householdId)),
                        "type" to JsonPrimitive(t.type.raw), "monthsAgo" to JsonPrimitive(monthsAgo(t.date)),
                        "amount" to amountJson(t.amount), "original" to amountJson(t.roundUpOriginal),
                        "roundUp" to amountJson(roundUp?.dec("amount")), "covered" to amountJson(t.goalCovered),
                        "fixedCost" to JsonPrimitive(t.fixedCostId != null), "goal" to JsonPrimitive(t.savingsGoalId != null),
                    ),
                )
            }
            val goals = snapshot.goals.sortedWith(compareBy({ it.name }, { areaName(it.householdId) })).map { g ->
                val saved = contributions.filter { it.str("savings_goal_id").equals(g.id, ignoreCase = true) }
                    .fold(BigDecimal.ZERO) { sum, c -> sum + (c.dec("amount") ?: BigDecimal.ZERO) }
                JsonObject(mapOf("name" to JsonPrimitive(g.name), "area" to JsonPrimitive(areaName(g.householdId)), "saved" to amountJson(saved)))
            }
            val booked = snapshot.transactions.mapNotNull { t -> t.fixedCostId?.let { it.lowercase() to t.fixedCostOccurrence } }.toSet()
            val costs = snapshot.fixedCosts.sortedBy { it.title }.map { c ->
                val open = if (c.automatic) emptyList() else
                    c.occurrences(LocalDate.now(zone)).filter { (c.id.lowercase() to it) !in booked }.map(::monthsAgo).sorted()
                JsonObject(
                    mapOf(
                        "title" to JsonPrimitive(c.title),
                        "skipped" to JsonArray((0..6).filter { de.pasukistudio.elyrabudget.data.Skipped.contains(c.skipped, day(it)) }.map { JsonPrimitive(it) }),
                        "open" to JsonArray(open.map { JsonPrimitive(it) }),
                    ),
                )
            }
            return JsonObject(mapOf("bookings" to JsonArray(bookings), "goals" to JsonArray(goals), "costs" to JsonArray(costs)))
        }
    }

    // MARK: Tagesbudget

    @Test
    fun dailyBudget() {
        for (case in load("daily-budget")) {
            val i = case.input
            val zone = ZoneId.of(i.text("zone")!!)
            val month = java.time.YearMonth.parse(i.text("month")!!)
            fun objects(key: String) = (i[key] as? JsonArray).orEmpty().map { it.jsonObject }
            val budgets = objects("budgets").map {
                de.pasukistudio.elyrabudget.data.Budget(
                    it.text("key")!!, "h", it.text("key")!!, "cart.fill", "#FF9500", BigDecimal.ZERO,
                    it["includesFixedCosts"]!!.jsonPrimitive.boolean, 0, false,
                )
            }
            val costs = objects("fixedCosts").map {
                val anchor = day(it.text("anchor")!!)
                FixedCost(
                    it.text("key")!!, "h", it.text("budget"), it.text("key")!!, BigDecimal(it.text("amount")!!),
                    Frequency.from(it.text("frequency")), Schedule.FIXED_DAY, anchor, null, it.text("dayOfMonth")!!.toInt(), false,
                    it["paused"]?.jsonPrimitive?.boolean == true, null, "", it.texts("skipped").joinToString(","),
                    installmentTotal = it.text("total")?.let(::BigDecimal),
                )
            }
            val transactions = objects("bookings").mapIndexed { index, it ->
                val date = day(it.text("day")!!)
                val saving = it.text("savings")
                Tx(
                    "t$index", "h", it.text("budget"), "Buchung", BigDecimal(it.text("amount")!!),
                    date.atTime(12, 0).atZone(zone).toInstant(), "", TransactionType.from(it.text("type")),
                    it.text("fixedCost"), date.takeIf { _ -> it.text("fixedCost") != null && it["special"]?.jsonPrimitive?.boolean != true },
                    null, it.text("covered")?.let(::BigDecimal), null,
                    savingsGoalId = saving?.let { "ziel" }, savingsGoalOccurrence = date.takeIf { saving == "automatic" },
                )
            }
            val goals = listOfNotNull(i["savingsGoal"]?.jsonObject).map {
                val saved = Contribution("c", "h", "g", BigDecimal(it.text("saved")!!), day(it.text("date")!!).atTime(12, 0).atZone(zone).toInstant(), "", false)
                Goal(
                    "g", "h", null, it.text("fixedCost"), "Ziel", false, BigDecimal("1000"), null, BigDecimal.ZERO, false,
                    Frequency.MONTHLY, day(it.text("date")!!), "banknote", "#34C759", 0, false, listOf(saved),
                )
            }
            val area = de.pasukistudio.elyrabudget.data.Household("h", "Haushalt", "house", "#000000", 0, false, BigDecimal(i.text("monthlyBudget")!!), 70, 100)
            val snapshot = de.pasukistudio.elyrabudget.data.Snapshot(listOf(area), budgets, costs, goals, transactions)
            val today = day(i.text("today")!!)
            val got = de.pasukistudio.elyrabudget.data.DayBudget.of(
                snapshot, setOf("h"), month, snapshot.effectiveMonthlyBudget(area, month), today, zone,
            )
            val want = case.expected.jsonObject
            assertAmount("${case.name} Limit", want["limit"], got.limit)
            assertAmount("${case.name} gebucht", want["bookedFixed"], got.bookedFixed)
            assertAmount("${case.name} offen", want["openFixed"], got.openFixed)
            assertAmount("${case.name} Sparen", want["savings"], got.savings)
            assertAmount("${case.name} Tagesbudget", want["allowance"], got.allowance)
            assertAmount("${case.name} je Resttag", want["perRemainingDay"], got.perRemainingDay(today))
            val days = want.getValue("days").jsonObject
            for (number in 1..got.dayCount) {
                val expected = days[number.toString()]?.jsonObject
                val actual = got.day(number)
                assertEquals("${case.name} Tag $number gebucht", expected != null, actual.bookingCount > 0)
                if (expected == null) continue
                assertAmount("${case.name} Tag $number", expected["spent"], actual.spent)
                assertAmount("${case.name} Tag $number variabel", expected["variable"], actual.variable)
                assertAmount("${case.name} Tag $number Einnahmen", expected["income"], actual.income)
            }
        }
    }

    // MARK: Marker

    private fun markerOutput(input: JsonObject): Map<String, String> {
        val created = ZoneId.of(input.text("createdIn")!!)
        val read = ZoneId.of(input.text("readIn")!!)
        val stored: Instant = LocalDateTime.parse(input.text("local")!!).atZone(created).toInstant()
        val day = OccurrenceDay.of(stored, read)
        val marker = DeterministicId.marker(input.text("id")!!, day)
        return mapOf(
            "fixedCostMarker" to marker,
            "savingsMarker" to marker,
            "skippedKey" to day.toString(),
            "fixedCostBookingID" to DeterministicId.uuid("fixedcost-booking|$marker").toString().uppercase(),
            "savingsBookingID" to DeterministicId.uuid("savings-booking|$marker").toString().uppercase(),
            "savingsContributionID" to DeterministicId.uuid("savings-contribution|$marker").toString().uppercase(),
        )
    }

    @Test
    fun occurrenceMarkers() {
        for (case in load("occurrence-markers").filter { it.knownIssue == null }) {
            val want = case.expected.jsonObject.mapValues { it.value.jsonPrimitive.content }
            assertEquals(case.name, want, markerOutput(case.input))
        }
    }

    /**
     * Zonen mehr als 12 Stunden auseinander und ähnliche Fälle: iOS liest den Tag hier heute anders, als es
     * gewollt wäre, und die Regel bleibt so (Entscheidung von Pascal). Android rechnet bewusst genauso.
     */
    @Test
    fun occurrenceMarkersWithKnownIssueBehaveLikeIosOnPurpose() {
        val known = load("occurrence-markers").filter { it.knownIssue != null }
        assertTrue(known.isNotEmpty())
        for (case in known) {
            val want = case.expected.jsonObject.mapValues { it.value.jsonPrimitive.content }
            assertEquals("${case.name} (${case.knownIssue})", want, markerOutput(case.input))
        }
    }
}
