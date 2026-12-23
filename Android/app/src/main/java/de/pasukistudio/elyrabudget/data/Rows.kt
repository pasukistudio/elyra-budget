package de.pasukistudio.elyrabudget.data

import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.JsonUnquotedLiteral
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import java.math.BigDecimal
import java.security.MessageDigest
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.util.UUID

/** Eine Zeile, so wie sie zum Server und zurück geht. */
typealias Row = Map<String, JsonElement>

/**
 * Die abgeglichenen Tabellen, Eltern vor Kindern. Die Reihenfolge und die
 * Namen entsprechen `SyncTable` in der iOS-App.
 */
enum class Table(val raw: String, val columns: List<String>) {
    HOUSEHOLDS(
        "households",
        listOf(
            "id", "name", "icon_name", "icon_color_hex", "sort_order", "is_archived",
            "standard_monthly_budget", "green_budget_threshold", "orange_budget_threshold",
            "round_up_enabled", "round_up_reserve_id",
            "created_at",
        ),
    ),
    BUDGETS(
        "budgets",
        listOf(
            "id", "household_id", "name", "icon_name", "icon_color_hex", "spending_limit",
            "includes_fixed_costs", "sort_order", "is_archived",
            // Wann archiviert wurde; leer bei aktiven Budgets und bei früher archivierten ohne Angabe.
            "archived_at",
            // Lücken zwischen Beenden und Wiederherstellen (`BudgetPauses`) und „von der Person gelöscht“. Beide sind
            // auf dem Server `not null`: Leer heißt hier „noch nicht geholt“ und geht nie hoch, siehe `SyncEngine`.
            "paused_periods", "is_hidden",
            // Die Limits früherer Monate (`BudgetLimits`). Steht nur auf dem Gerät in der Zeile: Zum Server geht sie
            // in einem eigenen Schritt, siehe `SyncEngine.syncLimitHistories`.
            BudgetLimits.COLUMN,
            "created_at",
        ),
    ),
    FIXED_COSTS(
        "fixed_costs",
        listOf(
            "id", "household_id", "budget_id", "title", "amount", "frequency", "schedule",
            "anchor_date", "configuration_effective_date", "day_of_month", "automatic_booking",
            "reminder_enabled", "is_paused", "pause_until", "note", "skipped_occurrences",
            // Wann die Fixkosten angelegt wurden (Server: timestamptz, Vorgabe now()); bestimmt die Reihenfolge der Liste.
            "created_at",
        ),
    ),
    /**
     * Fixkosten mit Gesamtbetrag. Eine eigene Tabelle, damit ältere Apps sie nicht für Fixkosten halten,
     * die ewig weiterlaufen. `amount` ist die reguläre Rate.
     */
    INSTALLMENT_PLANS(
        "installment_plans",
        listOf(
            "id", "household_id", "budget_id", "title", "amount", "frequency", "schedule",
            "anchor_date", "configuration_effective_date", "day_of_month", "automatic_booking",
            "reminder_enabled", "is_paused", "pause_until", "note", "skipped_occurrences", "created_at",
            "total_amount", "paid_before_amount", "paid_before_count",
        ),
    ),
    SAVINGS_GOALS(
        "savings_goals",
        listOf(
            "id", "household_id", "budget_id", "fixed_cost_id", "name", "type", "target_amount",
            "target_date", "contribution_amount", "frequency", "schedule", "anchor_date",
            "day_of_month", "automatic_booking", "note", "icon_name", "icon_color_hex",
            "sort_order", "is_archived", "skipped_occurrences",
            "created_at",
        ),
    ),
    TRANSACTIONS(
        "transactions",
        listOf(
            "id", "household_id", "budget_id", "title", "amount", "booked_at", "note", "type",
            "fixed_cost_id", "fixed_cost_occurrence_date", "fixed_cost_booking_automatic",
            "savings_goal_id", "savings_goal_covered_amount", "savings_goal_occurrence_date",
            "savings_contribution_id", "round_up_original_amount", "round_up_contribution_id",
            "receipt_path",
            // Wann die Buchung angelegt wurde (Server: timestamptz, Vorgabe now()).
            "created_at",
        ),
    ),
    CONTRIBUTIONS(
        "savings_contributions",
        listOf(
            "id", "household_id", "savings_goal_id", "amount", "booked_at", "note", "automatic",
            "occurrence_date", "transaction_id",
        ),
    ),
    ALLOCATIONS(
        "monthly_allocations",
        listOf("id", "household_id", "month", "amount"),
    );

    /**
     * Bei Bereichen, Budgets und Sparzielen bleibt `created_at` wie auf iOS Sache des Geräts (für die
     * Sicherung): Der Abgleich schickt es nicht und überschreibt einen vorhandenen Wert nicht.
     */
    val keepsCreationLocal: Boolean get() = this == HOUSEHOLDS || this == BUDGETS || this == SAVINGS_GOALS

    /** Spalte, die den Haushalt einer Zeile nennt. */
    val householdColumn: String get() = if (this == HOUSEHOLDS) "id" else "household_id"

    companion object {
        fun from(raw: String): Table? = entries.firstOrNull { it.raw == raw }
    }
}

// MARK: - Lesen

fun Row.str(key: String): String? = (this[key] as? JsonPrimitive)?.takeIf { it !is JsonNull }?.contentOrNull
fun Row.bool(key: String): Boolean? = (this[key] as? JsonPrimitive)?.booleanOrNull
fun Row.int(key: String): Int? = str(key)?.toBigDecimalOrNull()?.toInt()
fun Row.dec(key: String): BigDecimal? = str(key)?.toBigDecimalOrNull()
fun Row.id(): String = str("id").orEmpty()
fun Row.isDeleted(): Boolean = str("deleted_at") != null

// MARK: - Schreiben

object F {
    val nul: JsonElement = JsonNull
    fun s(value: String?): JsonElement = value?.let { JsonPrimitive(it) } ?: JsonNull
    fun b(value: Boolean?): JsonElement = value?.let { JsonPrimitive(it) } ?: JsonNull
    fun i(value: Int?): JsonElement = value?.let { JsonPrimitive(it) } ?: JsonNull

    /** Zahlen gehen ohne Rundung durch, `12.50` bleibt `12.50`. */
    @OptIn(kotlinx.serialization.ExperimentalSerializationApi::class)
    fun n(value: BigDecimal?): JsonElement =
        value?.let { JsonUnquotedLiteral(it.setScale(2, java.math.RoundingMode.HALF_UP).toPlainString()) } ?: JsonNull

    fun day(value: LocalDate?): JsonElement = value?.let { JsonPrimitive(it.toString()) } ?: JsonNull
    fun timestamp(value: Instant): JsonElement = JsonPrimitive(value.toString())

    /** Postgres liefert UUIDs klein geschrieben. */
    fun key(uuid: UUID): String = uuid.toString().lowercase()

    fun instant(text: String?): Instant? = text?.let {
        runCatching { java.time.OffsetDateTime.parse(it).toInstant() }.getOrNull()
    }

    fun date(text: String?): LocalDate? = text?.take(10)?.let { runCatching { LocalDate.parse(it) }.getOrNull() }
}

/**
 * Wann ein ohne Datum archiviertes Budget spätestens noch in Gebrauch war: seine letzte Buchung, sonst seine
 * Anlagezeit. Fehlt beides, ein Datum vor allem anderen.
 */
internal fun budgetArchiveStandIn(budget: Row, transactions: Collection<Row>, now: Instant): Instant {
    val lastBooking = transactions.filter { it.str("budget_id") == budget.id() }.mapNotNull { F.instant(it.str("booked_at")) }.maxOrNull()
    return (lastBooking ?: F.instant(budget.str("created_at")) ?: Instant.EPOCH).coerceAtMost(now)
}

/** Das Datum eines Zeitpunkts in der Zeitzone des Geräts. */
fun Instant.localDate(zone: ZoneId = ZoneId.systemDefault()): LocalDate = atZone(zone).toLocalDate()

/**
 * Feste IDs aus einem Namen, damit zwei Geräte offline dieselbe ID bilden.
 * Muss bytegenau wie `DeterministicID` in der iOS-App rechnen.
 */
object DeterministicId {
    fun uuid(name: String): UUID {
        val bytes = MessageDigest.getInstance("SHA-256").digest(name.toByteArray()).copyOf(16)
        bytes[6] = ((bytes[6].toInt() and 0x0F) or 0x50).toByte()
        bytes[8] = ((bytes[8].toInt() and 0x3F) or 0x80).toByte()
        var high = 0L
        var low = 0L
        for (i in 0 until 8) high = (high shl 8) or (bytes[i].toLong() and 0xFF)
        for (i in 8 until 16) low = (low shl 8) or (bytes[i].toLong() and 0xFF)
        return UUID(high, low)
    }

    /** ID des Monatsbudgets eines Haushalts; `month` irgendein Tag im Monat. */
    fun allocation(household: String, month: LocalDate): String =
        uuid("allocation|${household.lowercase()}|${month.year}-${month.monthValue}").toString().lowercase()

    /** ID der Rücklagen-Einzahlung einer aufgerundeten Buchung, wie `TransactionRoundUpService.contributionID`. */
    fun roundUpContribution(transactionId: String): String =
        uuid("roundup-contribution|${transactionId.uppercase()}").toString().lowercase()

    /** Neue ID einer zurückgeholten Buchung, wie `restore` in iOS; ein zweiter Aufruf findet sie so wieder. */
    fun restored(transactionId: String): String = uuid("restored|${transactionId.uppercase()}").toString().lowercase()

    /** Name der Markierung einer Fixkosten-Buchung, wie `FixedCostScheduler.marker`. */
    fun marker(fixedCostId: String, date: LocalDate): String =
        "${fixedCostId.uppercase()}-${date.year}-${date.monthValue}-${date.dayOfMonth}"
}
