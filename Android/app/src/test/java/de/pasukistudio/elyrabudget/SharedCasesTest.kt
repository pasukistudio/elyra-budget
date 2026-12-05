package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.DeterministicId
import de.pasukistudio.elyrabudget.data.F
import de.pasukistudio.elyrabudget.data.FixedCost
import de.pasukistudio.elyrabudget.data.Frequency
import de.pasukistudio.elyrabudget.data.Goal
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

    private fun load(file: String): List<Case> {
        var dir: File? = File(System.getProperty("user.dir")).absoluteFile
        while (dir != null && !File(dir, "shared-tests/$file.json").exists()) dir = dir.parentFile
        val text = (dir ?: error("shared-tests/ nicht gefunden")).resolve("shared-tests/$file.json").readText()
        val cases = Json.parseToJsonElement(text).jsonObject.getValue("cases").jsonArray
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
                day(i.text("anchor")!!), i.text("effective")?.let(::day), i["dayOfMonth"]?.jsonPrimitive?.int ?: 1, false,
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
            false, day(i.text("anchor")!!), Frequency.from(i.text("frequency")), Schedule.FIXED_DAY,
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
            BigDecimal(i.text("contribution") ?: "0"), automatic, Frequency.from(i.text("frequency")), day(i.text("anchor")!!), "banknote", "#34C759",
            0, false, contributions, Schedule.FIXED_DAY, i["dayOfMonth"]?.jsonPrimitive?.int ?: 1, i.texts("skipped").sorted().joinToString(","),
        )
        val result = SavingsForecast.calculate(goal, day(i.text("asOf")!!), zone, booked)
        val want = case.expected.jsonObject
        assertEquals("${case.name} Abschluss", want.text("completion"), result.estimatedCompletionDate?.toString())
        assertEquals("${case.name} im Plan", want["onTrack"]?.takeIf { it !is JsonNull }?.jsonPrimitive?.boolean, result.isOnTrack)
        assertEquals("${case.name} Erklärung", want["hasExplanation"]!!.jsonPrimitive.boolean, result.explanation != null)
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
