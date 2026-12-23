@file:OptIn(kotlinx.serialization.ExperimentalSerializationApi::class)

package de.pasukistudio.elyrabudget.data

import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import de.pasukistudio.elyrabudget.sync.ReceiptPath
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.JsonUnquotedLiteral
import java.math.BigDecimal
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.ZoneOffset
import java.time.temporal.ChronoUnit
import java.util.Base64

/** Fehler beim Sichern und Wiederherstellen; der Text ist für die Anzeige gedacht. */
class BackupException(message: String) : Exception(message) {
    companion object {
        fun invalidFile() = BackupException(Texts.s(R.string.data_backup_invalid_file))
        fun unsupportedVersion(version: Int) =
            BackupException(Texts.s(R.string.data_backup_newer_version, version))
        fun saveFailed(reason: String?) =
            BackupException(Texts.s(R.string.data_backup_save_failed, reason.orEmpty()))
    }
}

/** Die Einstellungen, die in `profiles` einer Sicherung stehen und hier eine Entsprechung haben. */
data class BackupProfile(
    val name: String = "",
    val appearance: String = "system",
    val accent: String = "blue",
    val customHex: String = "#007AFF",
    /** `null`, wenn die Sicherung keine bekannte Währung enthält. */
    val currency: String? = null,
    /** Die Schalter der Mitteilungen; ohne Angabe in der Sicherung bleibt jedes Feld `null`. */
    val notifications: BackupNotifications = BackupNotifications(),
)

/** Mitteilungs-Einstellungen aus `profiles`; `null` heißt: die Sicherung kennt das Feld nicht (ältere Sicherung). */
data class BackupNotifications(
    val budget: Boolean? = null,
    val savingsContribution: Boolean? = null,
    val syncError: Boolean? = null,
    val goalCompletion: Boolean? = null,
    val bookingFailure: Boolean? = null,
    val monthlySummary: Boolean? = null,
    val forecastRisk: Boolean? = null,
    val overdueFixedCost: Boolean? = null,
    val syncRecovery: Boolean? = null,
    val unusualExpense: Boolean? = null,
    val dailyDigest: Boolean? = null,
    val quietEnabled: Boolean? = null,
    val quietStart: Int? = null,
    val quietEnd: Int? = null,
) {
    /**
     * Die Mitteilungen nach dem Einspielen: fehlende Felder gelten als Standard der iOS-App.
     * Die Abgleich-Meldungen bleiben wie sie sind, wenn die Sicherung sie nicht nennt.
     */
    fun applyTo(current: de.pasukistudio.elyrabudget.notify.NotifyConfig): de.pasukistudio.elyrabudget.notify.NotifyConfig {
        val d = de.pasukistudio.elyrabudget.notify.NotifyConfig()
        return current.copy(
            budget = budget ?: d.budget,
            savingsContribution = savingsContribution ?: d.savingsContribution,
            syncError = syncError ?: current.syncError,
            goalCompletion = goalCompletion ?: d.goalCompletion,
            bookingFailure = bookingFailure ?: d.bookingFailure,
            monthlySummary = monthlySummary ?: d.monthlySummary,
            forecastRisk = forecastRisk ?: d.forecastRisk,
            overdueFixedCost = overdueFixedCost ?: d.overdueFixedCost,
            syncRecovery = syncRecovery ?: current.syncRecovery,
            unusualExpense = unusualExpense ?: d.unusualExpense,
            dailyDigest = dailyDigest ?: d.dailyDigest,
            quietEnabled = quietEnabled ?: d.quietEnabled,
            quietStart = (quietStart ?: d.quietStart).coerceIn(0, 23),
            quietEnd = (quietEnd ?: d.quietEnd).coerceIn(0, 23),
        )
    }

    companion object {
        fun of(c: de.pasukistudio.elyrabudget.notify.NotifyConfig) = BackupNotifications(
            c.budget, c.savingsContribution, c.syncError, c.goalCompletion, c.bookingFailure, c.monthlySummary,
            c.forecastRisk, c.overdueFixedCost, c.syncRecovery, c.unusualExpense, c.dailyDigest,
            c.quietEnabled, c.quietStart, c.quietEnd,
        )
    }
}

/** Das Ergebnis des Lesens: fertige Zeilen, Belege nach Serverpfad und die Einstellungen. */
class BackupPlan(
    val rows: Map<Table, List<Row>>,
    val receipts: Map<String, ByteArray>,
    val profile: BackupProfile?,
    /** Die Sicherung kennt keine Ratenzahlungen; die auf dem Gerät bleiben. */
    val keepsPlans: Boolean = false,
)

/**
 * Das Sicherungsformat der iOS-App (`ElyraBudgetBackupService`), Schema 1:
 * JSON, Daten als ISO-8601 ohne Sekundenbruchteile, Schlüssel sortiert,
 * Belege als base64 in `receiptData`. Dieses Objekt rechnet nur, es greift
 * nicht auf Android zu und ist deshalb auf der JVM prüfbar.
 */
object BackupCodec {
    const val SCHEMA_VERSION = 1
    const val DEFAULT_FILENAME = "ElyraBudget-Backup.json"

    private val writer = Json { prettyPrint = true }
    private val reader = Json { ignoreUnknownKeys = true }

    // MARK: - Export

    fun export(
        store: RowStore,
        receipt: (String) -> ByteArray?,
        profile: BackupProfile,
        zone: ZoneId,
        now: Instant = Instant.now(),
    ): ByteArray {
        fun rows(table: Table) = store.all(table).filter { !it.isDeleted() }.sortedBy { it.id() }
        fun instant(value: Instant) = JsonPrimitive(value.truncatedTo(ChronoUnit.SECONDS).toString())
        fun dayValue(text: String?): JsonElement? =
            F.date(text)?.let { instant(it.atStartOfDay(zone).toInstant()) }
        fun stamp(text: String?): JsonElement? = F.instant(text)?.let(::instant)
        val exported = instant(now)

        val groups = rows(Table.HOUSEHOLDS).sortedWith(compareBy({ it.int("sort_order") ?: 0 }, { it.str("name").orEmpty() }))
        val householdIds = groups.map { it.id() }.toSet()

        fun cost(r: Row): JsonObject = obj(
            "id" to uuid(r.id()),
            "title" to JsonPrimitive(r.str("title").orEmpty()),
            "amount" to number(r.dec("amount") ?: BigDecimal.ZERO),
            "frequencyRawValue" to JsonPrimitive(r.str("frequency") ?: Frequency.MONTHLY.raw),
            "scheduleRawValue" to JsonPrimitive(r.str("schedule") ?: Schedule.FIXED_DAY.raw),
            "anchorDate" to (dayValue(r.str("anchor_date")) ?: exported),
            "configurationEffectiveDate" to dayValue(r.str("configuration_effective_date")),
            "dayOfMonth" to JsonPrimitive(r.int("day_of_month") ?: 1),
            "automaticBooking" to JsonPrimitive(r.bool("automatic_booking") ?: true),
            "reminderEnabled" to JsonPrimitive(r.bool("reminder_enabled") ?: true),
            "isPaused" to JsonPrimitive(r.bool("is_paused") ?: false),
            "pauseUntil" to dayValue(r.str("pause_until")),
            "note" to JsonPrimitive(r.str("note").orEmpty()),
            "budgetID" to r.str("budget_id")?.let(::uuid),
            "groupID" to r.str("household_id")?.let(::uuid),
            "createdAt" to (stamp(r.str("created_at")) ?: exported),
            "updatedAt" to exported,
            "skippedOccurrences" to JsonPrimitive(r.str("skipped_occurrences").orEmpty()),
            "installmentTotal" to r.dec("total_amount")?.let(::number),
            "installmentPaidBeforeAmount" to r.dec("paid_before_amount")?.let(::number),
            "installmentPaidBeforeCount" to r.int("paid_before_count")?.let(::JsonPrimitive),
        )

        val root = obj(
            "schemaVersion" to JsonPrimitive(SCHEMA_VERSION),
            "exportedAt" to exported,
            "profiles" to JsonArray(
                listOf(
                    obj(
                        "name" to JsonPrimitive(profile.name),
                        "appearanceRawValue" to JsonPrimitive(profile.appearance),
                        "accentColorRawValue" to JsonPrimitive(profile.accent),
                        "customAccentHex" to JsonPrimitive(profile.customHex),
                        "currencyRawValue" to JsonPrimitive(Currencies.valid(profile.currency) ?: Currencies.DEFAULT),
                        "greenBudgetThreshold" to JsonPrimitive(70),
                        "orangeBudgetThreshold" to JsonPrimitive(100),
                        "budgetNotificationsEnabled" to JsonPrimitive(profile.notifications.budget ?: true),
                        "savingsContributionNotificationsEnabled" to JsonPrimitive(profile.notifications.savingsContribution ?: false),
                        "syncErrorNotificationsEnabled" to JsonPrimitive(profile.notifications.syncError ?: true),
                        "savingsGoalCompletionNotificationsEnabled" to JsonPrimitive(profile.notifications.goalCompletion ?: true),
                        "automaticBookingFailureNotificationsEnabled" to JsonPrimitive(profile.notifications.bookingFailure ?: true),
                        "monthlySummaryNotificationsEnabled" to JsonPrimitive(profile.notifications.monthlySummary ?: false),
                        "forecastRiskNotificationsEnabled" to JsonPrimitive(profile.notifications.forecastRisk ?: false),
                        "overdueFixedCostNotificationsEnabled" to JsonPrimitive(profile.notifications.overdueFixedCost ?: true),
                        "syncRecoveryNotificationsEnabled" to JsonPrimitive(profile.notifications.syncRecovery ?: false),
                        "feedbackStatusNotificationsEnabled" to JsonPrimitive(false),
                        "unusualExpenseNotificationsEnabled" to JsonPrimitive(profile.notifications.unusualExpense ?: false),
                        "dailyDigestNotificationsEnabled" to JsonPrimitive(profile.notifications.dailyDigest ?: false),
                        "appLockEnabled" to JsonPrimitive(false),
                        "notificationQuietHoursEnabled" to JsonPrimitive(profile.notifications.quietEnabled ?: true),
                        "notificationQuietHoursStart" to JsonPrimitive(profile.notifications.quietStart ?: 22),
                        "notificationQuietHoursEnd" to JsonPrimitive(profile.notifications.quietEnd ?: 7),
                        "createdAt" to exported,
                        "updatedAt" to exported,
                    ),
                ),
            ),
            "groups" to JsonArray(
                groups.map { r ->
                    obj(
                        "id" to uuid(r.id()),
                        "name" to JsonPrimitive(r.str("name").orEmpty()),
                        "iconName" to JsonPrimitive(r.str("icon_name") ?: "person.2.fill"),
                        "iconColorHex" to JsonPrimitive(r.str("icon_color_hex") ?: Repository.BRAND_HEX),
                        "sortOrder" to JsonPrimitive(r.int("sort_order") ?: 0),
                        "isArchived" to JsonPrimitive(r.bool("is_archived") ?: false),
                        "createdAt" to (stamp(r.str("created_at")) ?: exported),
                        "updatedAt" to exported,
                        "standardMonthlyBudget" to number(r.dec("standard_monthly_budget") ?: BigDecimal.ZERO),
                        "greenBudgetThreshold" to JsonPrimitive(r.int("green_budget_threshold") ?: 70),
                        "orangeBudgetThreshold" to JsonPrimitive(r.int("orange_budget_threshold") ?: 100),
                        "roundUpTransactionsEnabled" to JsonPrimitive(r.bool("round_up_enabled") ?: false),
                        "roundUpReserveID" to r.str("round_up_reserve_id")?.let(::uuid),
                        "currencyRawValue" to JsonPrimitive(r.str("currency")?.takeIf(String::isNotEmpty) ?: Currencies.DEFAULT),
                    )
                },
            ),
            "allocations" to JsonArray(
                rows(Table.ALLOCATIONS).mapNotNull { r ->
                    val household = r.str("household_id")?.takeIf { it in householdIds } ?: return@mapNotNull null
                    val month = F.date(r.str("month"))?.let { instant(StoredMonth.instant(it)) } ?: return@mapNotNull null
                    obj(
                        "groupID" to uuid(household),
                        "monthStart" to month,
                        "amount" to number(r.dec("amount") ?: BigDecimal.ZERO),
                        "createdAt" to exported,
                        "updatedAt" to exported,
                    )
                }.sortedBy { (it["groupID"] as JsonPrimitive).content + (it["monthStart"] as JsonPrimitive).content },
            ),
            "budgets" to JsonArray(
                rows(Table.BUDGETS).map { r ->
                    obj(
                        "id" to uuid(r.id()),
                        "name" to JsonPrimitive(r.str("name").orEmpty()),
                        "iconName" to JsonPrimitive(r.str("icon_name") ?: "cart.fill"),
                        "iconColorHex" to JsonPrimitive(r.str("icon_color_hex") ?: "#FF9500"),
                        "limit" to number(r.dec("spending_limit") ?: BigDecimal.ZERO),
                        "includesFixedCosts" to JsonPrimitive(r.bool("includes_fixed_costs") ?: true),
                        "groupID" to r.str("household_id")?.let(::uuid),
                        "sortOrder" to JsonPrimitive(r.int("sort_order") ?: 0),
                        "isArchived" to JsonPrimitive(r.bool("is_archived") ?: false),
                        "createdAt" to (stamp(r.str("created_at")) ?: exported),
                        "updatedAt" to exported,
                        "archivedAt" to stamp(r.str("archived_at")),
                        "pausedPeriods" to r.str("paused_periods")?.let(::JsonPrimitive),
                        "isHidden" to r.bool("is_hidden")?.let(::JsonPrimitive),
                        "limitHistory" to JsonPrimitive(r.str(BudgetLimits.COLUMN).orEmpty()),
                    )
                },
            ),
            "fixedCosts" to JsonArray(rows(Table.FIXED_COSTS).map(::cost)),
            // Unter eigenem Schlüssel, damit ältere Apps daraus keine Fixkosten ohne Ende machen.
            "installmentPlans" to JsonArray(rows(Table.INSTALLMENT_PLANS).map(::cost)),
            "savingsGoals" to JsonArray(
                rows(Table.SAVINGS_GOALS).map { r ->
                    obj(
                        "id" to uuid(r.id()),
                        "name" to JsonPrimitive(r.str("name").orEmpty()),
                        "typeRawValue" to JsonPrimitive(r.str("type") ?: "goal"),
                        "targetAmount" to r.dec("target_amount")?.let(::number),
                        "targetDate" to dayValue(r.str("target_date")),
                        "contributionAmount" to number(r.dec("contribution_amount") ?: BigDecimal.ZERO),
                        "frequencyRawValue" to JsonPrimitive(r.str("frequency") ?: Frequency.MONTHLY.raw),
                        "scheduleRawValue" to JsonPrimitive(r.str("schedule") ?: Schedule.FIXED_DAY.raw),
                        "anchorDate" to (dayValue(r.str("anchor_date")) ?: exported),
                        "dayOfMonth" to JsonPrimitive(r.int("day_of_month") ?: 1),
                        "automaticBooking" to JsonPrimitive(r.bool("automatic_booking") ?: false),
                        "note" to JsonPrimitive(r.str("note").orEmpty()),
                        "iconName" to JsonPrimitive(r.str("icon_name") ?: "banknote"),
                        "iconColorHex" to JsonPrimitive(r.str("icon_color_hex") ?: "#34C759"),
                        "sortOrder" to JsonPrimitive(r.int("sort_order") ?: 0),
                        "isArchived" to JsonPrimitive(r.bool("is_archived") ?: false),
                        "groupID" to r.str("household_id")?.let(::uuid),
                        "budgetID" to r.str("budget_id")?.let(::uuid),
                        "fixedCostID" to r.str("fixed_cost_id")?.let(::uuid),
                        "createdAt" to (stamp(r.str("created_at")) ?: exported),
                        "updatedAt" to exported,
                        "skippedOccurrences" to JsonPrimitive(r.str("skipped_occurrences").orEmpty()),
                    )
                },
            ),
            "contributions" to JsonArray(
                rows(Table.CONTRIBUTIONS).map { r ->
                    val booked = stamp(r.str("booked_at")) ?: exported
                    obj(
                        "id" to uuid(r.id()),
                        "amount" to number(r.dec("amount") ?: BigDecimal.ZERO),
                        "date" to booked,
                        "updatedAt" to booked,
                        "note" to JsonPrimitive(r.str("note").orEmpty()),
                        "automatic" to JsonPrimitive(r.bool("automatic") ?: false),
                        "occurrenceDate" to dayValue(r.str("occurrence_date")),
                        "goalID" to r.str("savings_goal_id")?.let(::uuid),
                        "transactionID" to r.str("transaction_id")?.let(::uuid),
                    )
                },
            ),
            "transactions" to JsonArray(
                rows(Table.TRANSACTIONS).map { r ->
                    val booked = stamp(r.str("booked_at")) ?: exported
                    val path = r.str("receipt_path")
                    val data = path?.let(receipt)
                    obj(
                        "id" to uuid(r.id()),
                        "title" to JsonPrimitive(r.str("title").orEmpty()),
                        "amount" to number(r.dec("amount") ?: BigDecimal.ZERO),
                        "date" to booked,
                        "note" to JsonPrimitive(r.str("note").orEmpty()),
                        "receiptFilename" to (if (data != null) path?.let(::receiptFilename)?.let { JsonPrimitive(it) } else null),
                        "receiptRecordName" to (if (data != null) JsonPrimitive("receipt-${r.id().uppercase()}") else null),
                        "receiptData" to data?.let { JsonPrimitive(Base64.getEncoder().encodeToString(it)) },
                        "typeRawValue" to JsonPrimitive(r.str("type") ?: TransactionType.EXPENSE.raw),
                        "budgetID" to r.str("budget_id")?.let(::uuid),
                        "groupID" to r.str("household_id")?.let(::uuid),
                        "fixedCostID" to r.str("fixed_cost_id")?.let(::uuid),
                        "fixedCostOccurrenceDate" to dayValue(r.str("fixed_cost_occurrence_date")),
                        "fixedCostBookingAutomatic" to r.bool("fixed_cost_booking_automatic")?.let { JsonPrimitive(it) },
                        "savingsGoalCoveredAmount" to r.dec("savings_goal_covered_amount")?.let(::number),
                        "savingsGoalID" to r.str("savings_goal_id")?.let(::uuid),
                        "savingsContributionID" to r.str("savings_contribution_id")?.let(::uuid),
                        "savingsGoalOccurrenceDate" to dayValue(r.str("savings_goal_occurrence_date")),
                        "roundUpOriginalAmount" to r.dec("round_up_original_amount")?.let(::number),
                        "roundUpSavingsContributionID" to r.str("round_up_contribution_id")?.let(::uuid),
                        "createdAt" to (stamp(r.str("created_at")) ?: booked),
                        "updatedAt" to booked,
                    )
                },
            ),
        )
        return writer.encodeToString(JsonElement.serializer(), root).toByteArray(Charsets.UTF_8)
    }

    // MARK: - Import

    /**
     * Liest und prüft eine Sicherung (der Android- wie der iOS-App) und bereitet die Zeilen vor.
     * Geändert wird dabei nichts. `shrink` verkleinert Belege über dem Limit des Servers;
     * gibt es `null`, wird der Beleg weggelassen.
     */
    fun parse(
        data: ByteArray,
        zone: ZoneId,
        shrink: (ByteArray) -> ByteArray? = { it },
    ): BackupPlan {
        val root = try {
            reader.parseToJsonElement(String(data, Charsets.UTF_8)) as? JsonObject ?: throw BackupException.invalidFile()
        } catch (error: BackupException) {
            throw error
        } catch (error: Exception) {
            throw BackupException.invalidFile()
        }
        val version = root.integer("schemaVersion") ?: throw BackupException.invalidFile()
        root.timestamp("exportedAt") ?: throw BackupException.invalidFile()
        val profiles = root.list("profiles")
        val groups = root.list("groups")
        val allocations = root.list("allocations")
        val budgets = root.list("budgets")
        val fixedCosts = root.list("fixedCosts")
        // Fehlt der Schlüssel, weiß die Sicherung nichts von Ratenzahlungen.
        val hasPlans = "installmentPlans" in root
        val plans = if (hasPlans) root.list("installmentPlans") else emptyList()
        val goals = root.list("savingsGoals")
        val contributions = root.list("contributions")
        val transactions = root.list("transactions")
        if (version > SCHEMA_VERSION) throw BackupException.unsupportedVersion(version)

        fun unique(items: List<JsonObject>) {
            val ids = items.map { it.uuid("id") ?: throw BackupException.invalidFile() }
            if (ids.toSet().size != ids.size) throw BackupException.invalidFile()
        }
        listOf(groups, budgets, fixedCosts + plans, goals, contributions, transactions).forEach(::unique)

        val groupIds = groups.map { it.uuid("id")!! }.toSet()
        val budgetIds = budgets.map { it.uuid("id")!! }.toSet()
        val fixedCostIds = fixedCosts.map { it.uuid("id")!! }.toSet()
        val goalIds = goals.map { it.uuid("id")!! }.toSet()

        // Allocation-ID und Eindeutigkeit wie die Schlüssel der iOS-App: Bereich und Monat.
        val allocationRows = LinkedHashMap<String, Row>()
        for (item in allocations) {
            val group = item.uuid("groupID") ?: throw BackupException.invalidFile()
            if (group !in groupIds) throw BackupException.invalidFile()
            val month = StoredMonth.firstDay(item.timestamp("monthStart") ?: throw BackupException.invalidFile())
            val id = DeterministicId.allocation(group, month)
            if (allocationRows.containsKey(id)) throw BackupException.invalidFile()
            allocationRows[id] = row(
                Table.ALLOCATIONS,
                "id" to F.s(id), "household_id" to F.s(group), "month" to F.day(month),
                "amount" to F.n(item.decimal("amount") ?: throw BackupException.invalidFile()),
            )
        }

        // Nur echte Beziehungen werden geprüft, die reinen IDs an Buchungen sind Verlauf.
        fun ok(id: String?, known: Set<String>) = id == null || id in known
        if (!budgets.all { ok(it.uuid("groupID"), groupIds) } ||
            !(fixedCosts + plans).all { ok(it.uuid("groupID"), groupIds) && ok(it.uuid("budgetID"), budgetIds) } ||
            !goals.all { ok(it.uuid("groupID"), groupIds) && ok(it.uuid("budgetID"), budgetIds) && ok(it.uuid("fixedCostID"), fixedCostIds) } ||
            !contributions.all { ok(it.uuid("goalID"), goalIds) } ||
            !transactions.all { ok(it.uuid("groupID"), groupIds) && ok(it.uuid("budgetID"), budgetIds) }
        ) {
            throw BackupException.invalidFile()
        }

        val firstGroup = groups
            .sortedWith(compareBy({ it.integer("sortOrder") ?: 0 }, { it.text("name").orEmpty() }))
            .firstOrNull()?.uuid("id")
        fun fallback(): String = firstGroup ?: throw BackupException.invalidFile()

        val profileCurrency = profiles.firstOrNull()?.text("currencyRawValue")?.takeIf(String::isNotEmpty) ?: Currencies.DEFAULT
        val out = Table.entries.associateWith { mutableListOf<Row>() }
        val budgetHousehold = HashMap<String, String>()
        val costHousehold = HashMap<String, String>()
        val goalHousehold = HashMap<String, String>()

        for (item in groups) {
            val id = item.uuid("id")!!
            out.getValue(Table.HOUSEHOLDS) += row(
                Table.HOUSEHOLDS,
                "id" to F.s(id),
                "name" to F.s(item.text("name") ?: throw BackupException.invalidFile()),
                "icon_name" to F.s(item.text("iconName") ?: "person.2.fill"),
                "icon_color_hex" to F.s(item.text("iconColorHex") ?: Repository.BRAND_HEX),
                "sort_order" to F.i(item.integer("sortOrder") ?: 0),
                "is_archived" to F.b(item.flag("isArchived") ?: false),
                "standard_monthly_budget" to F.n(item.decimal("standardMonthlyBudget") ?: BigDecimal.ZERO),
                "green_budget_threshold" to F.i(item.integer("greenBudgetThreshold") ?: 70),
                "orange_budget_threshold" to F.i(item.integer("orangeBudgetThreshold") ?: 100),
                "round_up_enabled" to F.b(item.flag("roundUpTransactionsEnabled") ?: false),
                "round_up_reserve_id" to F.s(item.uuid("roundUpReserveID")),
                "created_at" to F.s(item.timestamp("createdAt")?.toString()),
            ) + (
                // Ältere Sicherungen kennen die Währung des Bereichs nicht: Es gilt die des Profils der Sicherung.
                "currency" to F.s(item.text("currencyRawValue")?.takeIf(String::isNotEmpty) ?: profileCurrency)
                )
        }
        out.getValue(Table.ALLOCATIONS) += allocationRows.values

        for (item in budgets) {
            val id = item.uuid("id")!!
            val household = item.uuid("groupID") ?: fallback()
            budgetHousehold[id] = household
            out.getValue(Table.BUDGETS) += row(
                Table.BUDGETS,
                "id" to F.s(id), "household_id" to F.s(household),
                "name" to F.s(item.text("name") ?: throw BackupException.invalidFile()),
                "icon_name" to F.s(item.text("iconName") ?: "cart.fill"),
                "icon_color_hex" to F.s(item.text("iconColorHex") ?: "#FF9500"),
                "spending_limit" to F.n(item.decimal("limit") ?: throw BackupException.invalidFile()),
                "includes_fixed_costs" to F.b(item.flag("includesFixedCosts") ?: true),
                "sort_order" to F.i(item.integer("sortOrder") ?: 0),
                "is_archived" to F.b(item.flag("isArchived") ?: false),
                // Fehlt in älteren Sicherungen.
                "archived_at" to F.s(item.timestamp("archivedAt")?.toString()),
                // Ebenso; leer heißt „unbekannt“, dann behält der Server seine Werte.
                "paused_periods" to F.s(item.text("pausedPeriods")),
                "is_hidden" to F.b(item.flag("isHidden")),
                BudgetLimits.COLUMN to F.s(item.text("limitHistory").orEmpty()),
                "created_at" to F.s(item.timestamp("createdAt")?.toString()),
            )
        }

        /** Ein Budget des anderen Bereichs würde der Server ablehnen. */
        fun budgetRef(budget: String?, household: String) = budget?.takeIf { budgetHousehold[it] == household }

        val planIds = plans.map { it.uuid("id")!! }.toSet()
        for (item in fixedCosts + plans) {
            val id = item.uuid("id")!!
            val household = item.uuid("groupID") ?: item.uuid("budgetID")?.let { budgetHousehold[it] } ?: fallback()
            costHousehold[id] = household
            val anchor = item.timestamp("anchorDate") ?: throw BackupException.invalidFile()
            val table = if (id in planIds) Table.INSTALLMENT_PLANS else Table.FIXED_COSTS
            val extra = if (table != Table.INSTALLMENT_PLANS) emptyArray() else arrayOf(
                "total_amount" to F.n(item.decimal("installmentTotal") ?: throw BackupException.invalidFile()),
                "paid_before_amount" to F.n(item.decimal("installmentPaidBeforeAmount") ?: BigDecimal.ZERO),
                "paid_before_count" to F.i(item.integer("installmentPaidBeforeCount") ?: 0),
            )
            out.getValue(table) += row(
                table,
                "id" to F.s(id), "household_id" to F.s(household),
                "budget_id" to F.s(budgetRef(item.uuid("budgetID"), household)),
                "title" to F.s(item.text("title") ?: throw BackupException.invalidFile()),
                "amount" to F.n(item.decimal("amount") ?: throw BackupException.invalidFile()),
                "frequency" to F.s(Frequency.from(item.text("frequencyRawValue")).raw),
                "schedule" to F.s(Schedule.from(item.text("scheduleRawValue")).raw),
                "anchor_date" to F.day(OccurrenceDay.of(anchor, zone)),
                "configuration_effective_date" to F.day(item.timestamp("configurationEffectiveDate")?.let { OccurrenceDay.of(it, zone) }),
                "day_of_month" to F.i(item.integer("dayOfMonth") ?: OccurrenceDay.of(anchor, zone).dayOfMonth),
                "automatic_booking" to F.b(item.flag("automaticBooking") ?: true),
                "reminder_enabled" to F.b(item.flag("reminderEnabled") ?: true),
                "is_paused" to F.b(item.flag("isPaused") ?: false),
                "pause_until" to F.day(item.timestamp("pauseUntil")?.atZone(zone)?.toLocalDate()),
                "note" to F.s(item.text("note").orEmpty()),
                "skipped_occurrences" to F.s(item.text("skippedOccurrences").orEmpty()),
                "created_at" to F.s(item.timestamp("createdAt")?.toString()),
                *extra,
            )
        }

        for (item in goals) {
            val id = item.uuid("id")!!
            val household = item.uuid("groupID") ?: item.uuid("budgetID")?.let { budgetHousehold[it] }
                ?: item.uuid("fixedCostID")?.let { costHousehold[it] } ?: fallback()
            goalHousehold[id] = household
            val anchor = item.timestamp("anchorDate") ?: throw BackupException.invalidFile()
            out.getValue(Table.SAVINGS_GOALS) += row(
                Table.SAVINGS_GOALS,
                "id" to F.s(id), "household_id" to F.s(household),
                "budget_id" to F.s(budgetRef(item.uuid("budgetID"), household)),
                "fixed_cost_id" to F.s(item.uuid("fixedCostID")?.takeIf { costHousehold[it] == household }),
                "name" to F.s(item.text("name") ?: throw BackupException.invalidFile()),
                "type" to F.s(if (item.text("typeRawValue") == "reserve") "reserve" else "goal"),
                "target_amount" to F.n(item.decimal("targetAmount")),
                "target_date" to F.day(item.timestamp("targetDate")?.atZone(zone)?.toLocalDate()),
                "contribution_amount" to F.n(item.decimal("contributionAmount") ?: BigDecimal.ZERO),
                "frequency" to F.s(Frequency.from(item.text("frequencyRawValue")).raw),
                "schedule" to F.s(Schedule.from(item.text("scheduleRawValue")).raw),
                "anchor_date" to F.day(OccurrenceDay.of(anchor, zone)),
                "day_of_month" to F.i(item.integer("dayOfMonth") ?: OccurrenceDay.of(anchor, zone).dayOfMonth),
                "automatic_booking" to F.b(item.flag("automaticBooking") ?: false),
                "note" to F.s(item.text("note").orEmpty()),
                "icon_name" to F.s(item.text("iconName") ?: "banknote"),
                "icon_color_hex" to F.s(item.text("iconColorHex") ?: "#34C759"),
                "sort_order" to F.i(item.integer("sortOrder") ?: 0),
                "is_archived" to F.b(item.flag("isArchived") ?: false),
                "skipped_occurrences" to F.s(item.text("skippedOccurrences").orEmpty()),
                "created_at" to F.s(item.timestamp("createdAt")?.toString()),
            )
        }

        for (item in contributions) {
            // Eine Einzahlung ohne Sparziel hat hier keinen Platz.
            val goal = item.uuid("goalID") ?: continue
            out.getValue(Table.CONTRIBUTIONS) += row(
                Table.CONTRIBUTIONS,
                "id" to F.s(item.uuid("id")), "household_id" to F.s(goalHousehold.getValue(goal)),
                "savings_goal_id" to F.s(goal),
                "amount" to F.n(item.decimal("amount") ?: throw BackupException.invalidFile()),
                "booked_at" to F.timestamp(item.timestamp("date") ?: throw BackupException.invalidFile()),
                "note" to F.s(item.text("note").orEmpty()),
                "automatic" to F.b(item.flag("automatic") ?: false),
                "occurrence_date" to F.day(item.timestamp("occurrenceDate")?.let { OccurrenceDay.of(it, zone) }),
                "transaction_id" to F.s(item.uuid("transactionID")),
            )
        }

        val receipts = LinkedHashMap<String, ByteArray>()
        for (item in transactions) {
            val id = item.uuid("id")!!
            val household = item.uuid("groupID") ?: item.uuid("budgetID")?.let { budgetHousehold[it] } ?: fallback()
            var path: String? = null
            val bytes = item.text("receiptData")?.let {
                try { Base64.getMimeDecoder().decode(it) } catch (error: IllegalArgumentException) { throw BackupException.invalidFile() }
            }
            if (bytes != null && bytes.isNotEmpty()) {
                val prepared = if (bytes.size > ReceiptPath.SIZE_LIMIT) shrink(bytes) else bytes
                if (prepared != null) {
                    val name = item.text("receiptFilename")?.takeIf(::isSafeReceiptName)
                        ?: "$id.${extension(prepared)}"
                    path = ReceiptPath.make(household, id, name)
                    receipts[path] = prepared
                }
            }
            out.getValue(Table.TRANSACTIONS) += row(
                Table.TRANSACTIONS,
                "id" to F.s(id), "household_id" to F.s(household),
                "budget_id" to F.s(budgetRef(item.uuid("budgetID"), household)),
                "title" to F.s(item.text("title") ?: throw BackupException.invalidFile()),
                "amount" to F.n((item.decimal("amount") ?: throw BackupException.invalidFile()).abs()),
                "booked_at" to F.timestamp(item.timestamp("date") ?: throw BackupException.invalidFile()),
                "note" to F.s(item.text("note").orEmpty()),
                "type" to F.s(TransactionType.from(item.text("typeRawValue")).raw),
                "fixed_cost_id" to F.s(item.uuid("fixedCostID")),
                "fixed_cost_occurrence_date" to F.day(item.timestamp("fixedCostOccurrenceDate")?.let { OccurrenceDay.of(it, zone) }),
                "fixed_cost_booking_automatic" to F.b(item.flag("fixedCostBookingAutomatic")),
                "savings_goal_id" to F.s(item.uuid("savingsGoalID")),
                "savings_goal_covered_amount" to F.n(item.decimal("savingsGoalCoveredAmount")),
                "savings_goal_occurrence_date" to F.day(item.timestamp("savingsGoalOccurrenceDate")?.let { OccurrenceDay.of(it, zone) }),
                "savings_contribution_id" to F.s(item.uuid("savingsContributionID")),
                "round_up_original_amount" to F.n(item.decimal("roundUpOriginalAmount")),
                "round_up_contribution_id" to F.s(item.uuid("roundUpSavingsContributionID")),
                "receipt_path" to F.s(path),
                "created_at" to F.s(item.timestamp("createdAt")?.toString()),
            )
        }

        val profile = profiles.firstOrNull()?.let {
            BackupProfile(
                name = it.text("name").orEmpty(),
                appearance = it.text("appearanceRawValue")?.takeIf(String::isNotEmpty) ?: "system",
                accent = it.text("accentColorRawValue")?.takeIf(String::isNotEmpty) ?: "blue",
                customHex = it.text("customAccentHex")?.takeIf(String::isNotEmpty) ?: "#007AFF",
                // Eine unbekannte Währung der Sicherung gilt nicht; die Einstellung bleibt dann.
                currency = Currencies.valid(it.text("currencyRawValue")),
                notifications = BackupNotifications(
                    budget = it.flag("budgetNotificationsEnabled"),
                    savingsContribution = it.flag("savingsContributionNotificationsEnabled"),
                    syncError = it.flag("syncErrorNotificationsEnabled"),
                    goalCompletion = it.flag("savingsGoalCompletionNotificationsEnabled"),
                    bookingFailure = it.flag("automaticBookingFailureNotificationsEnabled"),
                    monthlySummary = it.flag("monthlySummaryNotificationsEnabled"),
                    forecastRisk = it.flag("forecastRiskNotificationsEnabled"),
                    overdueFixedCost = it.flag("overdueFixedCostNotificationsEnabled"),
                    syncRecovery = it.flag("syncRecoveryNotificationsEnabled"),
                    unusualExpense = it.flag("unusualExpenseNotificationsEnabled"),
                    dailyDigest = it.flag("dailyDigestNotificationsEnabled"),
                    quietEnabled = it.flag("notificationQuietHoursEnabled"),
                    quietStart = it.integer("notificationQuietHoursStart"),
                    quietEnd = it.integer("notificationQuietHoursEnd"),
                ),
            )
        }
        return BackupPlan(out, receipts, profile, keepsPlans = !hasPlans)
    }

    /** Ersetzt alles im Speicher durch den Inhalt der Sicherung, ganz oder gar nicht. */
    fun apply(plan: BackupPlan, store: RowStore) {
        store.transaction {
            // Eine Sicherung ohne Beleg (der war beim Sichern nicht auf dem Gerät) löscht ihn nicht:
            // Der Pfad der Buchung bleibt, sonst entfernte der nächste Abgleich die Datei vom Server.
            val keptReceipts = store.all(Table.TRANSACTIONS).mapNotNull { row ->
                row.str("receipt_path")?.let { row.id().lowercase() to it }
            }.toMap()
            // Ratenzahlungen auf dem Gerät, deren Bereich die Sicherung zurückbringt: Ohne sie würde der
            // nächste Abgleich sie im Konto löschen.
            val groups = plan.rows.getValue(Table.HOUSEHOLDS).map { it.id() }.toSet()
            val budgets = plan.rows.getValue(Table.BUDGETS).map { it.id() }.toSet()
            val taken = plan.rows.getValue(Table.FIXED_COSTS).map { it.id() }.toSet()
            val kept = if (!plan.keepsPlans) emptyList() else store.all(Table.INSTALLMENT_PLANS)
                .filter { it.str("household_id") in groups && it.id() !in taken }
                .map { item -> if (item.str("budget_id")?.let { it in budgets } == false) item + ("budget_id" to F.nul) else item }
            for (table in Table.entries.reversed()) {
                for (existing in store.all(table)) store.delete(table, existing.id())
            }
            for (item in kept) store.put(Table.INSTALLMENT_PLANS, item)
            for (table in Table.entries) {
                for (item in plan.rows.getValue(table)) {
                    val kept = if (table == Table.TRANSACTIONS && item.str("receipt_path") == null) keptReceipts[item.id().lowercase()] else null
                    store.put(table, if (kept != null) item + ("receipt_path" to F.s(kept)) else item)
                }
            }
        }
    }

    // MARK: - Hilfen

    /** Der Dateiname aus einem Belegpfad, wie `SyncReceipt.filename(fromPath:)`. */
    fun receiptFilename(path: String): String? {
        val last = path.split('/').lastOrNull()?.takeIf { it.isNotEmpty() } ?: return null
        val name = try {
            String(Base64.getUrlDecoder().decode(last), Charsets.UTF_8)
        } catch (error: IllegalArgumentException) {
            return null
        }
        return name.takeIf { it.isNotEmpty() && !it.contains('/') && it != ".." && it != "." }
    }

    private fun extension(data: ByteArray) = when (ReceiptPath.contentType(data)) {
        "application/pdf" -> "pdf"
        "image/png" -> "png"
        else -> "jpg"
    }

    private fun row(table: Table, vararg values: Pair<String, JsonElement>): Row {
        val given = values.toMap()
        return table.columns.associateWith { given[it] ?: F.nul }
    }

    /** Swift schreibt UUIDs groß; gelesen wird jede Schreibweise. */
    private fun uuid(value: String): JsonElement = JsonPrimitive(value.uppercase())

    private fun number(value: BigDecimal): JsonElement =
        JsonUnquotedLiteral(if (value.signum() == 0) "0" else value.stripTrailingZeros().toPlainString())

    /** Ein Objekt mit sortierten Schlüsseln, `null` fällt weg wie bei `encodeIfPresent`. */
    private fun obj(vararg pairs: Pair<String, JsonElement?>): JsonObject {
        val sorted = pairs.filter { it.second != null }.sortedBy { it.first }
        return JsonObject(sorted.associate { it.first to it.second!! }.let { LinkedHashMap(it) })
    }

    private fun JsonObject.value(key: String): JsonPrimitive? =
        (this[key] as? JsonPrimitive)?.takeIf { it !is JsonNull }

    private fun JsonObject.list(key: String): List<JsonObject> {
        val array = this[key] as? JsonArray ?: throw BackupException.invalidFile()
        return array.map { it as? JsonObject ?: throw BackupException.invalidFile() }
    }

    private fun JsonObject.text(key: String): String? =
        value(key)?.also { if (!it.isString) throw BackupException.invalidFile() }?.content

    private fun JsonObject.integer(key: String): Int? =
        value(key)?.let { it.content.toBigDecimalOrNull()?.toInt() ?: throw BackupException.invalidFile() }

    private fun JsonObject.flag(key: String): Boolean? =
        value(key)?.let { it.content.toBooleanStrictOrNull() ?: throw BackupException.invalidFile() }

    private fun JsonObject.decimal(key: String): BigDecimal? =
        value(key)?.let { it.content.toBigDecimalOrNull() ?: throw BackupException.invalidFile() }

    private fun JsonObject.uuid(key: String): String? =
        value(key)?.let {
            runCatching { java.util.UUID.fromString(it.content).toString().lowercase() }.getOrNull()
                ?: throw BackupException.invalidFile()
        }

    private fun JsonObject.timestamp(key: String): Instant? =
        value(key)?.let { parseInstant(it.content) ?: throw BackupException.invalidFile() }

    private fun parseInstant(text: String): Instant? =
        runCatching { java.time.OffsetDateTime.parse(text).toInstant() }.getOrNull()
            ?: runCatching { Instant.parse(text) }.getOrNull()
}

/** Ein Belegname ohne Pfadanteil: nicht leer, ohne `/` und NUL, nicht `.` oder `..`. */
internal fun isSafeReceiptName(name: String): Boolean =
    name.isNotEmpty() && name != "." && name != ".." && '/' !in name && '\u0000' !in name

/**
 * Der Monat eines Monatsbudgets als Zeitpunkt, in jeder Zone derselbe (iOS `AllocationMonthKey`).
 * Geschrieben wird 12 Uhr UTC am Ersten. Ältere Sicherungen nennen Mitternacht am Ersten in der Zone des
 * Geräts von damals; das liegt zwischen 10 Uhr UTC am Tag davor (UTC+14) und 12 Uhr UTC am Ersten (UTC-12).
 * 14 Stunden später ist es in UTC also immer der richtige Monat.
 */
internal object StoredMonth {
    fun instant(day: LocalDate): Instant = day.withDayOfMonth(1).atTime(12, 0).toInstant(ZoneOffset.UTC)

    fun firstDay(stored: Instant): LocalDate = stored.plus(14, ChronoUnit.HOURS).atZone(ZoneOffset.UTC).toLocalDate().withDayOfMonth(1)
}
