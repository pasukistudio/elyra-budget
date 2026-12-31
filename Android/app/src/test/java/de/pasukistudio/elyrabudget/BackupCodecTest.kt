package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.BackupCodec
import de.pasukistudio.elyrabudget.data.BackupException
import de.pasukistudio.elyrabudget.data.BackupProfile
import de.pasukistudio.elyrabudget.data.DeterministicId
import de.pasukistudio.elyrabudget.data.Frequency
import de.pasukistudio.elyrabudget.data.Schedule
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.TransactionType
import de.pasukistudio.elyrabudget.data.dec
import de.pasukistudio.elyrabudget.data.id
import de.pasukistudio.elyrabudget.data.str
import de.pasukistudio.elyrabudget.sync.ReceiptPath
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.math.BigDecimal
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId

class BackupCodecTest {
    private val zone = ZoneId.of("Europe/Berlin")
    private val now = Instant.parse("2026-12-02T10:00:00Z")
    private val profile = BackupProfile("Pascal", "dark", "green", "#112233")

    private fun device(): Device = Device(FakeServer(), "me")

    private fun filled(): Device {
        val d = device()
        d.repo.ensureDefaultHousehold()
        val household = d.repo.snapshot().households.first().id
        d.repo.saveBudget(null, household, "Essen", "cart.fill", "#FF9500", BigDecimal("300"), true)
        val budget = d.repo.snapshot().budgets.first().id
        d.repo.saveTransaction(null, household, budget, "Rewe; \"Markt\"", BigDecimal("12.50"), LocalDate.of(2026, 11, 20), "Notiz\nzwei", TransactionType.EXPENSE, id = "aaaaaaaa-0000-0000-0000-000000000001")
        d.repo.saveFixedCost(null, household, budget, "Miete", BigDecimal("800"), Frequency.MONTHLY, Schedule.FIXED_DAY, LocalDate.of(2026, 1, 1), false, "")
        d.repo.setMonthlyBudget(household, java.time.YearMonth.of(2026, 12), BigDecimal("1500"))
        return d
    }

    private fun root(data: ByteArray): JsonObject = Json.parseToJsonElement(String(data)).jsonObject

    @Test
    fun exportHasEveryKeyTheIosDecoderRequires() {
        val d = filled()
        // Beleg anhängen.
        val tx = d.store.all(Table.TRANSACTIONS).first()
        val path = ReceiptPath.make(tx.str("household_id")!!, tx.id(), "beleg.jpg")
        d.store.put(Table.TRANSACTIONS, tx + ("receipt_path" to de.pasukistudio.elyrabudget.data.F.s(path)))
        val bytes = byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 1, 2, 3)
        val json = root(BackupCodec.export(d.store, { if (it == path) bytes else null }, profile, zone, now))

        assertEquals("1", json["schemaVersion"]!!.jsonPrimitive.content)
        assertEquals("2026-12-02T10:00:00Z", json["exportedAt"]!!.jsonPrimitive.content)
        val required = mapOf(
            "profiles" to listOf("name", "appearanceRawValue", "accentColorRawValue", "customAccentHex", "currencyRawValue", "greenBudgetThreshold",
                "orangeBudgetThreshold", "budgetNotificationsEnabled", "savingsContributionNotificationsEnabled", "syncErrorNotificationsEnabled",
                "savingsGoalCompletionNotificationsEnabled", "automaticBookingFailureNotificationsEnabled", "monthlySummaryNotificationsEnabled",
                "forecastRiskNotificationsEnabled", "overdueFixedCostNotificationsEnabled", "syncRecoveryNotificationsEnabled",
                "feedbackStatusNotificationsEnabled", "unusualExpenseNotificationsEnabled", "dailyDigestNotificationsEnabled", "appLockEnabled",
                "notificationQuietHoursEnabled", "notificationQuietHoursStart", "notificationQuietHoursEnd", "createdAt", "updatedAt"),
            "groups" to listOf("id", "name", "iconName", "iconColorHex", "sortOrder", "isArchived", "createdAt", "updatedAt", "standardMonthlyBudget", "roundUpTransactionsEnabled"),
            "allocations" to listOf("groupID", "monthStart", "amount", "createdAt", "updatedAt"),
            "budgets" to listOf("id", "name", "iconName", "iconColorHex", "limit", "includesFixedCosts", "sortOrder", "isArchived", "createdAt", "updatedAt"),
            "fixedCosts" to listOf("id", "title", "amount", "frequencyRawValue", "scheduleRawValue", "anchorDate", "dayOfMonth", "automaticBooking",
                "reminderEnabled", "isPaused", "note", "createdAt", "updatedAt"),
            "savingsGoals" to emptyList(),
            "contributions" to emptyList(),
            "transactions" to listOf("id", "title", "amount", "date", "note", "typeRawValue", "createdAt", "updatedAt"),
        )
        for ((key, fields) in required) {
            val list = json[key]!!.jsonArray
            for (item in list) for (field in fields) assertNotNull("$key.$field", item.jsonObject[field])
        }
        assertEquals(1, json["profiles"]!!.jsonArray.size)
        val exported = json["transactions"]!!.jsonArray.first().jsonObject
        // UUIDs groß, Beträge als Zahl, Datum ohne Sekundenbruchteile.
        assertEquals(exported["id"]!!.jsonPrimitive.content, exported["id"]!!.jsonPrimitive.content.uppercase())
        assertFalse(exported["amount"]!!.jsonPrimitive.isString)
        assertEquals("12.5", exported["amount"]!!.jsonPrimitive.content)
        assertTrue(Regex("""\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ""").matches(exported["date"]!!.jsonPrimitive.content))
        assertEquals("beleg.jpg", exported["receiptFilename"]!!.jsonPrimitive.content)
        assertEquals("receipt-" + tx.id().uppercase(), exported["receiptRecordName"]!!.jsonPrimitive.content)
        assertArrayEquals(bytes, java.util.Base64.getDecoder().decode(exported["receiptData"]!!.jsonPrimitive.content))
        // Schlüssel sind sortiert.
        val keys = exported.keys.toList()
        assertEquals(keys.sorted(), keys)
        // Leere Felder fehlen, statt null zu sein (wie bei encodeIfPresent).
        assertNull(json["transactions"]!!.jsonArray.first().jsonObject["roundUpOriginalAmount"])
    }

    @Test
    fun notificationSettingsRoundTripAndApplyToDeviceConfig() {
        val custom = de.pasukistudio.elyrabudget.data.BackupNotifications(
            budget = false, savingsContribution = true, syncError = false, goalCompletion = false, bookingFailure = false,
            monthlySummary = true, forecastRisk = true, overdueFixedCost = false, syncRecovery = true,
            unusualExpense = true, dailyDigest = true, quietEnabled = false, quietStart = 20, quietEnd = 6,
        )
        val d = filled()
        val bytes = BackupCodec.export(d.store, { null }, profile.copy(notifications = custom), zone, now)
        val read = BackupCodec.parse(bytes, zone).profile!!
        assertEquals(custom, read.notifications)
        val applied = read.notifications.applyTo(de.pasukistudio.elyrabudget.notify.NotifyConfig())
        assertEquals(false, applied.budget)
        assertEquals(true, applied.dailyDigest)
        assertEquals(20, applied.quietStart)
        assertEquals(6, applied.quietEnd)
        assertEquals(false, applied.quietEnabled)
    }

    @Test
    fun olderBackupWithoutNotificationFieldsUsesDefaultsButKeepsSyncSwitches() {
        val d = filled()
        val json = String(BackupCodec.export(d.store, { null }, profile, zone, now), Charsets.UTF_8)
        val stripped = json.lines().filterNot { l ->
            listOf("NotificationsEnabled", "notificationQuietHours").any { it in l }
        }.joinToString("\n")
        val read = BackupCodec.parse(stripped.toByteArray(), zone).profile!!
        assertEquals(de.pasukistudio.elyrabudget.data.BackupNotifications(), read.notifications)
        val current = de.pasukistudio.elyrabudget.notify.NotifyConfig(budget = false, syncError = false, syncRecovery = true, dailyDigest = true)
        val applied = read.notifications.applyTo(current)
        val defaults = de.pasukistudio.elyrabudget.notify.NotifyConfig()
        assertEquals(defaults.budget, applied.budget)
        assertEquals(defaults.dailyDigest, applied.dailyDigest)
        assertEquals(false, applied.syncError)
        assertEquals(true, applied.syncRecovery)
    }

    @Test
    fun roundTripKeepsAllRowsAndReceipts() {
        val d = filled()
        val tx = d.store.all(Table.TRANSACTIONS).first()
        val path = ReceiptPath.make(tx.str("household_id")!!, tx.id(), "beleg.pdf")
        d.store.put(Table.TRANSACTIONS, tx + ("receipt_path" to de.pasukistudio.elyrabudget.data.F.s(path)))
        val pdf = "%PDF-1.4 test".toByteArray()
        val data = BackupCodec.export(d.store, { pdf.takeIf { _ -> it == path } }, profile, zone, now)

        val plan = BackupCodec.parse(data, zone)
        assertEquals("dark", plan.profile!!.appearance)
        assertEquals("#112233", plan.profile.customHex)
        for (table in listOf(Table.HOUSEHOLDS, Table.BUDGETS, Table.FIXED_COSTS, Table.TRANSACTIONS, Table.ALLOCATIONS)) {
            val expected = d.store.all(table).associateBy { it.id() }
            val actual = plan.rows.getValue(table).associateBy { it.id() }
            assertEquals(table.raw, expected.keys, actual.keys)
            for ((key, row) in expected) {
                for (column in table.columns) {
                    // Die Sicherung speichert Zeitpunkte auf die Sekunde genau.
                    if (column == "created_at") {
                        assertEquals("${table.raw}.$column", row[column].norm()?.take(19), actual.getValue(key)[column].norm()?.take(19))
                        continue
                    }
                    assertEquals("${table.raw}.$column", row[column].norm(), actual.getValue(key)[column].norm())
                }
            }
        }
        assertArrayEquals(pdf, plan.receipts[path])

        // Wiederherstellen in ein leeres Gerät.
        val other = device()
        BackupCodec.apply(plan, other.store)
        assertEquals(d.store.all(Table.TRANSACTIONS).size, other.store.all(Table.TRANSACTIONS).size)
        assertEquals("Rewe; \"Markt\"", other.store.all(Table.TRANSACTIONS).first().str("title"))
        assertEquals(BigDecimal("12.50"), other.store.all(Table.TRANSACTIONS).first().dec("amount"))
    }

    private fun kotlinx.serialization.json.JsonElement?.norm(): String? =
        if (this == null || this is kotlinx.serialization.json.JsonNull) null else jsonPrimitive.content

    /** Eine Sicherung, wie die iOS-App sie schreibt: große UUIDs, ISO ohne Bruchteile, fehlende Optionals. */
    private val iosBackup = """
    {
      "schemaVersion" : 1,
      "exportedAt" : "2026-11-30T08:15:00Z",
      "profiles" : [
        { "name" : "Anna", "appearanceRawValue" : "light", "accentColorRawValue" : "purple", "customAccentHex" : "#007AFF",
          "currencyRawValue" : "EUR", "greenBudgetThreshold" : 70, "orangeBudgetThreshold" : 100 }
      ],
      "groups" : [
        { "id" : "11111111-2222-3333-4444-555555555555", "name" : "Persönlich", "iconName" : "person.fill", "iconColorHex" : "#1D5C43",
          "sortOrder" : 0, "isArchived" : false, "createdAt" : "2026-01-01T00:00:00Z", "updatedAt" : "2026-01-01T00:00:00Z",
          "standardMonthlyBudget" : 1200.5, "greenBudgetThreshold" : 60, "roundUpTransactionsEnabled" : false },
        { "id" : "11111111-2222-3333-4444-666666666666", "name" : "Haushalt", "iconName" : "house.fill", "iconColorHex" : "#FF9500",
          "sortOrder" : 1, "isArchived" : false, "createdAt" : "2026-01-01T00:00:00Z", "updatedAt" : "2026-01-01T00:00:00Z",
          "standardMonthlyBudget" : 0, "roundUpTransactionsEnabled" : false }
      ],
      "allocations" : [
        { "groupID" : "11111111-2222-3333-4444-555555555555", "monthStart" : "2026-11-30T23:00:00Z", "amount" : 999,
          "createdAt" : "2026-01-01T00:00:00Z", "updatedAt" : "2026-01-01T00:00:00Z" }
      ],
      "budgets" : [
        { "id" : "AAAAAAAA-0000-0000-0000-000000000001", "name" : "Essen", "iconName" : "cart.fill", "iconColorHex" : "#FF9500", "limit" : 300,
          "includesFixedCosts" : true, "groupID" : "11111111-2222-3333-4444-555555555555", "sortOrder" : 0, "isArchived" : false,
          "createdAt" : "2026-01-01T00:00:00Z", "updatedAt" : "2026-01-01T00:00:00Z" }
      ],
      "fixedCosts" : [
        { "id" : "BBBBBBBB-0000-0000-0000-000000000001", "title" : "Miete", "amount" : 800, "frequencyRawValue" : "monthly", "scheduleRawValue" : "fixedDay",
          "anchorDate" : "2025-12-31T23:00:00Z", "dayOfMonth" : 1, "automaticBooking" : true, "reminderEnabled" : true, "isPaused" : false, "note" : "",
          "budgetID" : "AAAAAAAA-0000-0000-0000-000000000001", "groupID" : "11111111-2222-3333-4444-555555555555",
          "createdAt" : "2026-01-01T00:00:00Z", "updatedAt" : "2026-01-01T00:00:00Z" }
      ],
      "savingsGoals" : [],
      "contributions" : [],
      "transactions" : [
        { "id" : "CCCCCCCC-0000-0000-0000-000000000001", "title" : "Rewe", "amount" : 12.34, "date" : "2026-11-20T11:30:00Z", "note" : "",
          "typeRawValue" : "expense", "budgetID" : "AAAAAAAA-0000-0000-0000-000000000001", "groupID" : "11111111-2222-3333-4444-555555555555",
          "fixedCostID" : "DDDDDDDD-0000-0000-0000-000000000009",
          "receiptFilename" : "kassenbon.jpg", "receiptData" : "/9gBAg==",
          "createdAt" : "2026-11-20T11:30:00Z", "updatedAt" : "2026-11-20T11:30:00Z" }
      ]
    }
    """.trimIndent()

    @Test
    fun readsAnIosBackup() {
        val plan = BackupCodec.parse(iosBackup.toByteArray(), zone)
        assertEquals("Anna", plan.profile!!.name)
        assertEquals("purple", plan.profile.accent)
        val household = "11111111-2222-3333-4444-555555555555"
        val groups = plan.rows.getValue(Table.HOUSEHOLDS).associateBy { it.id() }
        assertEquals(setOf(household, "11111111-2222-3333-4444-666666666666"), groups.keys)
        assertEquals(BigDecimal("1200.50"), groups.getValue(household).dec("standard_monthly_budget"))
        assertEquals("60", groups.getValue(household).str("green_budget_threshold"))
        assertEquals("100", groups.getValue(household).str("orange_budget_threshold"))

        // Monatsbudget: Berliner Mitternacht des 1. Dezember, ID wie auf dem Server.
        val allocation = plan.rows.getValue(Table.ALLOCATIONS).single()
        assertEquals("2026-12-01", allocation.str("month"))
        assertEquals(DeterministicId.allocation(household, LocalDate.of(2026, 12, 1)), allocation.id())

        val cost = plan.rows.getValue(Table.FIXED_COSTS).single()
        assertEquals("bbbbbbbb-0000-0000-0000-000000000001", cost.id())
        assertEquals("2026-01-01", cost.str("anchor_date"))
        assertEquals("aaaaaaaa-0000-0000-0000-000000000001", cost.str("budget_id"))

        val tx = plan.rows.getValue(Table.TRANSACTIONS).single()
        assertEquals(household, tx.str("household_id"))
        assertEquals(BigDecimal("12.34"), tx.dec("amount"))
        assertEquals("2026-11-20T11:30:00Z", tx.str("booked_at"))
        // Verweise ohne Ziel bleiben als Verlauf erhalten.
        assertEquals("dddddddd-0000-0000-0000-000000000009", tx.str("fixed_cost_id"))
        val path = tx.str("receipt_path")!!
        assertEquals("$household/${tx.id()}/" + java.util.Base64.getUrlEncoder().withoutPadding().encodeToString("kassenbon.jpg".toByteArray()), path)
        assertArrayEquals(byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 1, 2), plan.receipts[path])
    }

    private fun fails(message: String, json: String) {
        try {
            BackupCodec.parse(json.toByteArray(), zone)
            fail("erwartet: $message")
        } catch (error: BackupException) {
            assertEquals(message, error.message)
        }
    }

    @Test
    fun rejectsBrokenFiles() {
        val invalid = "Die Sicherungsdatei ist ungültig oder unvollständig."
        fails(invalid, "kein json")
        fails(invalid, "[]")
        fails(invalid, iosBackup.replace("\"transactions\"", "\"other\""))
        fails("Diese Sicherungsdatei benötigt eine neuere App-Version (Version 2).", iosBackup.replace("\"schemaVersion\" : 1", "\"schemaVersion\" : 2"))
        // Doppelte ID.
        fails(invalid, iosBackup.replace("\"id\" : \"11111111-2222-3333-4444-666666666666\"", "\"id\" : \"11111111-2222-3333-4444-555555555555\""))
        // Verweis auf einen Bereich, den es nicht gibt.
        fails(invalid, iosBackup.replace("\"groupID\" : \"11111111-2222-3333-4444-555555555555\", \"sortOrder\"", "\"groupID\" : \"99999999-2222-3333-4444-555555555555\", \"sortOrder\""))
        // Betrag fehlt.
        fails(invalid, iosBackup.replace("\"amount\" : 12.34,", ""))
        // Zwei Monatsbudgets für denselben Monat.
        val allocation = Regex("""\{ "groupID".*?\}""", RegexOption.DOT_MATCHES_ALL).find(iosBackup)!!.value
        fails(invalid, iosBackup.replace(allocation, "$allocation, $allocation"))
    }

    @Test
    fun applyReplacesEverythingOrNothing() {
        val d = filled()
        val plan = BackupCodec.parse(iosBackup.toByteArray(), zone)
        BackupCodec.apply(plan, d.store)
        assertEquals(2, d.store.all(Table.HOUSEHOLDS).size)
        assertEquals(1, d.store.all(Table.TRANSACTIONS).size)
        assertEquals("Rewe", d.store.all(Table.TRANSACTIONS).single().str("title"))
        assertTrue(d.store.all(Table.BUDGETS).none { it.str("name") == "Essen" && it.id() != "aaaaaaaa-0000-0000-0000-000000000001" })
    }

    @Test
    fun foreignBudgetsAreDroppedAndMissingAreasFallBack() {
        val pair = "\"budgetID\" : \"AAAAAAAA-0000-0000-0000-000000000001\", \"groupID\" : \"11111111-2222-3333-4444-555555555555\""
        val at = iosBackup.lastIndexOf(pair)
        // Die Buchung gehört nun einem anderen Bereich als ihr Budget.
        val json = iosBackup.substring(0, at) + pair.replace("555555555555", "666666666666") + iosBackup.substring(at + pair.length)
        val tx = BackupCodec.parse(json.toByteArray(), zone).rows.getValue(Table.TRANSACTIONS).single()
        assertEquals("11111111-2222-3333-4444-666666666666", tx.str("household_id"))
        assertNull(tx.str("budget_id"))
    }

    @Test
    fun receiptFilenameInvertsThePath() {
        val path = ReceiptPath.make("h", "t", "Kassenbon äöü 1.jpg")
        assertEquals("Kassenbon äöü 1.jpg", BackupCodec.receiptFilename(path))
        assertNull(BackupCodec.receiptFilename("h/t/@@@"))
    }

    @Test
    fun aMonthlyBudgetKeepsItsMonthInEveryZone() {
        val d = filled()
        val text = String(BackupCodec.export(d.store, { null }, profile, zone, now))
        val exported = root(text.toByteArray()).getValue("allocations").jsonArray.single().jsonObject.getValue("monthStart").jsonPrimitive.content
        // Mitternacht am 1. Dezember in UTC+14, Berlin und UTC-12, dazu die heutige Form der iOS-App.
        val stored = listOf(exported, "2026-11-30T10:00:00Z", "2026-11-30T23:00:00Z", "2026-12-01T12:00:00Z")
        for (value in stored) {
            val data = text.replace("\"monthStart\": \"$exported\"", "\"monthStart\": \"$value\"").toByteArray()
            for (reader in listOf("Pacific/Kiritimati", "Europe/Berlin", "UTC", "America/New_York", "Etc/GMT+12")) {
                val rows = BackupCodec.parse(data, ZoneId.of(reader)).rows.getValue(Table.ALLOCATIONS)
                assertEquals("$value in $reader", "2026-12-01", rows.single().str("month"))
            }
        }
    }

    @Test
    fun monthlyBudgetsAreWrittenAtNoonUtcLikeIos() {
        for (writer in listOf("Pacific/Kiritimati", "Europe/Berlin", "America/New_York")) {
            val data = BackupCodec.export(filled().store, { null }, profile, ZoneId.of(writer), now)
            val month = root(data).getValue("allocations").jsonArray.single().jsonObject.getValue("monthStart").jsonPrimitive.content
            assertEquals(writer, "2026-12-01T12:00:00Z", month)
        }
    }
}
