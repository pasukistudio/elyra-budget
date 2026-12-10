package de.pasukistudio.elyrabudget.data

import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import java.math.BigDecimal
import java.math.RoundingMode
import java.util.UUID
import kotlinx.serialization.json.JsonElement

/** So hießen die Rücklagen früherer Versionen in beiden Sprachen; sie werden weiter gefunden. */
private val KNOWN_RESERVE_NAMES = setOf("Aufrundungs-Rücklage", "Round-Up Reserve")

/** Der Name einer neuen Rücklage, in der Sprache des Geräts. Gefunden wird sie über `round_up_reserve_id`. */
fun roundUpReserveName(): String = Texts.s(R.string.round_up_reserve_name)

private fun roundUpNote(title: String): String = Texts.s(R.string.round_up_note, title)

/** Die Notiz in jeder Sprache, damit eine Einzahlung eines Geräts in der anderen Sprache nicht umgeschrieben wird. */
private fun isKnownRoundUpNote(note: String?, title: String): Boolean =
    note == roundUpNote(title) || note == "Aufrundung für $title" || note == "Round-up for $title"

private fun Table.complete(vararg values: Pair<String, JsonElement>): Row {
    val given = values.toMap()
    return columns.associateWith { given[it] ?: F.nul }
}

/**
 * Schwellen und Aufrunden eines Bereichs speichern. Einschalten gilt nur für Buchungen ab jetzt:
 * bestehende Buchungen behalten ihren Betrag. Ausschalten lässt Gerundetes und die Rücklage stehen.
 */
fun Repository.saveAreaOptions(id: String, green: Int, orange: Int, roundUp: Boolean) {
    val old = store.get(Table.HOUSEHOLDS, id) ?: return
    val wasOn = old.bool("round_up_enabled") == true
    store.transaction {
        store.put(
            Table.HOUSEHOLDS,
            old + ("green_budget_threshold" to F.i(green)) + ("orange_budget_threshold" to F.i(orange)) +
                ("round_up_enabled" to F.b(roundUp)),
        )
        if (roundUp && !wasOn) RoundUpRun(this, id).reserve()
    }
}

/** Eine Buchung wurde schon einmal gerundet, nur dann darf der Reparaturlauf sie anfassen. */
private fun Row.wasRoundedUp(): Boolean = str("round_up_original_amount") != null || str("round_up_contribution_id") != null

/** Rundungsarbeit für einen Bereich; die Rücklage wird erst angelegt, wenn sie gebraucht wird. */
private class RoundUpRun(val repo: Repository, val householdId: String) {
    val store get() = repo.store
    var changed = 0
    private var reserveId: String? = null

    fun reserve(): String {
        reserveId?.let { return it }
        val current = store.get(Table.HOUSEHOLDS, householdId) ?: error("Bereich fehlt")
        val known = current.str("round_up_reserve_id")?.lowercase()?.takeIf { store.get(Table.SAVINGS_GOALS, it) != null }
        val found = known ?: store.all(Table.SAVINGS_GOALS, householdId).firstOrNull {
            !it.isDeleted() && it.bool("is_archived") != true && it.str("type") == "reserve" && it.str("name") in KNOWN_RESERVE_NAMES
        }?.id()
        val id = found ?: F.key(UUID.randomUUID()).also { created ->
            store.put(
                Table.SAVINGS_GOALS,
                Table.SAVINGS_GOALS.complete(
                    "id" to F.s(created), "household_id" to F.s(householdId),
                    "name" to F.s(roundUpReserveName()), "type" to F.s("reserve"),
                    "contribution_amount" to F.n(BigDecimal.ZERO),
                    "frequency" to F.s("monthly"), "schedule" to F.s("fixedDay"),
                    "anchor_date" to F.day(java.time.LocalDate.now()), "day_of_month" to F.i(1),
                    "automatic_booking" to F.b(false),
                    "note" to F.s(Texts.s(R.string.round_up_reserve_note)),
                    "icon_name" to F.s("arrow.up.right.circle.fill"), "icon_color_hex" to F.s(Repository.BRAND_HEX),
                    "sort_order" to F.i(store.all(Table.SAVINGS_GOALS, householdId).size),
                    "is_archived" to F.b(false), "skipped_occurrences" to F.s(""),
                    "created_at" to F.timestamp(java.time.Instant.now()),
                ),
            )
            changed++
        }
        if (current.str("round_up_reserve_id")?.lowercase() != id) {
            store.put(Table.HOUSEHOLDS, current + ("round_up_reserve_id" to F.s(id)))
            changed++
        }
        reserveId = id
        return id
    }

    /** Entfernt Einzahlung und Marken einer Buchung, ohne den Betrag zu ändern. */
    fun removeContribution(tx: Row) {
        val key = tx.str("round_up_contribution_id")?.lowercase() ?: return
        store.delete(Table.CONTRIBUTIONS, key)
        store.put(Table.TRANSACTIONS, tx + ("round_up_contribution_id" to F.nul))
        changed++
    }

    /** Rundet eine Buchung auf `base` (den ursprünglichen Betrag) und pflegt die Einzahlung. Schreibt nur bei Änderung. */
    fun apply(tx: Row, base: BigDecimal? = null) {
        if (tx.isDeleted()) return
        // Aufrunden gilt nur für Ausgaben, die man selbst einträgt: Buchungen aus Fixkosten bleiben, wie sie sind.
        if (tx.str("fixed_cost_id") != null) return
        // Eine Buchung aus einem Sparziel bleibt ganz in Ruhe, auch eine früher gerundete (wie iOS `isExcluded`).
        if (tx.str("savings_goal_id") != null) return
        if (tx.str("type") != "expense") {
            // Was keine gerundete Ausgabe mehr ist, verliert auch den Originalbetrag (wie in iOS).
            removeContribution(tx)
            store.get(Table.TRANSACTIONS, tx.id())?.takeIf { it.str("round_up_original_amount") != null }?.let {
                store.put(Table.TRANSACTIONS, it + ("round_up_original_amount" to F.nul))
                changed++
            }
            return
        }
        val original = base ?: tx.dec("round_up_original_amount") ?: tx.dec("amount") ?: return
        if (original.signum() <= 0) return
        val rounded = original.setScale(0, RoundingMode.UP)
        val difference = rounded - original
        var current = tx
        val newOriginal = if (difference.signum() > 0) original else null
        val oldOriginal = tx.dec("round_up_original_amount")
        val originalSame = if (oldOriginal == null || newOriginal == null) oldOriginal == newOriginal else oldOriginal.compareTo(newOriginal) == 0
        if ((tx.dec("amount") ?: BigDecimal.ZERO).compareTo(rounded) != 0 || !originalSame) {
            current = current + ("amount" to F.n(rounded)) + ("round_up_original_amount" to F.n(newOriginal))
            store.put(Table.TRANSACTIONS, current)
            changed++
        }
        if (difference.signum() <= 0) {
            removeContribution(current); return
        }
        val reserveKey = reserve()
        val title = tx.str("title").orEmpty()
        val note = roundUpNote(title)
        // Dieselbe Buchung bekommt auf jedem Gerät dieselbe ID (wie iOS), so entstehen nie zwei Einzahlungen.
        val fixedKey = DeterministicId.roundUpContribution(tx.id())
        val contributionKey = tx.str("round_up_contribution_id")?.lowercase()
        val existing = contributionKey?.let { store.get(Table.CONTRIBUTIONS, it) } ?: store.get(Table.CONTRIBUTIONS, fixedKey)
        if (existing != null) {
            if (contributionKey == null || store.get(Table.CONTRIBUTIONS, contributionKey) == null) {
                store.get(Table.TRANSACTIONS, tx.id())?.let { store.put(Table.TRANSACTIONS, it + ("round_up_contribution_id" to F.s(existing.id()))) }
            }
            val same = (existing.dec("amount") ?: BigDecimal.ZERO).compareTo(difference) == 0 &&
                existing.str("booked_at") == tx.str("booked_at") && isKnownRoundUpNote(existing.str("note"), title) &&
                existing.str("savings_goal_id")?.lowercase() == reserveKey &&
                existing.str("household_id")?.lowercase() == householdId.lowercase()
            if (!same) {
                store.put(
                    Table.CONTRIBUTIONS,
                    existing + ("amount" to F.n(difference)) + ("booked_at" to (tx["booked_at"] ?: F.nul)) +
                        ("note" to F.s(note)) + ("savings_goal_id" to F.s(reserveKey)) +
                        // Zieht die Buchung in einen anderen Bereich um, geht die Einzahlung mit.
                        ("household_id" to F.s(householdId)),
                )
                changed++
            }
        } else {
            val id = fixedKey
            store.put(
                Table.CONTRIBUTIONS,
                Table.CONTRIBUTIONS.complete(
                    "id" to F.s(id), "household_id" to F.s(householdId), "savings_goal_id" to F.s(reserveKey),
                    "amount" to F.n(difference), "booked_at" to (tx["booked_at"] ?: F.nul), "note" to F.s(note),
                    "automatic" to F.b(true), "occurrence_date" to F.day(tx.str("booked_at")?.let { runCatching { java.time.Instant.parse(it).atZone(java.time.ZoneId.systemDefault()).toLocalDate() }.getOrNull() }),
                    "transaction_id" to F.s(tx.id()),
                ),
            )
            store.put(Table.TRANSACTIONS, current + ("round_up_contribution_id" to F.s(id)))
            changed++
        }
    }
}

/**
 * Nach dem Speichern einer Buchung: bei eingeschaltetem Aufrunden wird sie jetzt gerundet. Bei
 * ausgeschaltetem Aufrunden fällt eine alte Differenz weg, wenn der Betrag geändert wurde.
 * Wurde der gerundete Betrag unverändert übernommen, bleibt der Originalbetrag die Grundlage.
 */
internal fun Repository.roundUpSavedTransaction(
    id: String, previousAmount: BigDecimal?, previousOriginal: BigDecimal?,
    previousType: String? = null, previousHousehold: String? = null,
) {
    val tx = store.get(Table.TRANSACTIONS, id) ?: return
    if (tx.str("fixed_cost_id") != null || tx.str("savings_goal_id") != null) return
    val householdId = tx.str("household_id") ?: return
    val household = store.get(Table.HOUSEHOLDS, householdId) ?: return
    val amount = tx.dec("amount") ?: return
    val unchanged = previousAmount != null && previousAmount.compareTo(amount) == 0
    if (household.bool("round_up_enabled") == true) {
        RoundUpRun(this, householdId).apply(tx, if (unchanged) previousOriginal else amount)
    } else if (tx.wasRoundedUp() && (!unchanged || tx.str("type") != (previousType ?: tx.str("type")) ||
            !householdId.equals(previousHousehold ?: householdId, ignoreCase = true) || tx.str("type") != "expense")) {
        // Auch ohne neuen Betrag: Art- oder Bereichswechsel in einen Bereich ohne Aufrunden lässt die alte Differenz nicht stehen.
        val run = RoundUpRun(this, householdId)
        run.removeContribution(tx)
        store.get(Table.TRANSACTIONS, id)?.let { store.put(Table.TRANSACTIONS, it + ("round_up_original_amount" to F.nul)) }
    }
}

/**
 * Repariert Buchungen, die schon einmal gerundet wurden (Marke gesetzt) in Bereichen mit
 * eingeschaltetem Aufrunden. Neue Buchungen werden beim Speichern gerundet, ältere bleiben
 * unberührt. Es wird nur geschrieben, was sich ändert, damit der Abgleich nichts Neues sieht.
 */
fun Repository.applyRoundUps(): Int {
    var changed = 0
    store.transaction {
        for (household in store.all(Table.HOUSEHOLDS)) {
            if (household.bool("round_up_enabled") != true || household.isDeleted()) continue
            val run = RoundUpRun(this, household.id())
            for (tx in store.all(Table.TRANSACTIONS, household.id())) {
                if (tx.isDeleted() || !tx.wasRoundedUp()) continue
                run.apply(tx)
            }
            changed += run.changed
        }
    }
    return changed
}
