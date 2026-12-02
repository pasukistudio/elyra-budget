package de.pasukistudio.elyrabudget.data

import java.math.BigDecimal
import java.math.RoundingMode
import java.util.UUID
import kotlinx.serialization.json.JsonElement

const val ROUND_UP_RESERVE_NAME = "Aufrundungs-Rücklage"

private fun Table.complete(vararg values: Pair<String, JsonElement>): Row {
    val given = values.toMap()
    return columns.associateWith { given[it] ?: F.nul }
}

/** Schwellen und Aufrunden eines Bereichs speichern. Beim Einschalten werden bestehende Ausgaben aufgerundet. */
fun Repository.saveAreaOptions(id: String, green: Int, orange: Int, roundUp: Boolean) {
    val old = store.get(Table.HOUSEHOLDS, id) ?: return
    store.put(
        Table.HOUSEHOLDS,
        old + ("green_budget_threshold" to F.i(green)) + ("orange_budget_threshold" to F.i(orange)) +
            ("round_up_enabled" to F.b(roundUp)),
    )
    if (roundUp) applyRoundUps()
}

/**
 * Rundet Ausgaben in Bereichen mit eingeschaltetem Aufrunden auf ganze Beträge. Die Differenz
 * landet als Einzahlung in der Rücklage des Bereichs. Es wird nur geschrieben, was sich ändert,
 * damit der Abgleich nicht bei jedem Start Änderungen sieht.
 */
fun Repository.applyRoundUps(): Int {
    var changed = 0
    store.transaction {
        for (household in store.all(Table.HOUSEHOLDS)) {
            if (household.bool("round_up_enabled") != true || household.isDeleted()) continue
            val householdId = household.id()
            var reserveId: String? = null
            fun reserve(): String {
                reserveId?.let { return it }
                val current = store.get(Table.HOUSEHOLDS, householdId) ?: household
                val known = current.str("round_up_reserve_id")?.lowercase()?.takeIf { store.get(Table.SAVINGS_GOALS, it) != null }
                val found = known ?: store.all(Table.SAVINGS_GOALS, householdId).firstOrNull {
                    !it.isDeleted() && it.bool("is_archived") != true && it.str("type") == "reserve" && it.str("name") == ROUND_UP_RESERVE_NAME
                }?.id()
                val id = found ?: F.key(UUID.randomUUID()).also { created ->
                    store.put(
                        Table.SAVINGS_GOALS,
                        Table.SAVINGS_GOALS.complete(
                            "id" to F.s(created), "household_id" to F.s(householdId),
                            "name" to F.s(ROUND_UP_RESERVE_NAME), "type" to F.s("reserve"),
                            "contribution_amount" to F.n(BigDecimal.ZERO),
                            "frequency" to F.s("monthly"), "schedule" to F.s("fixedDay"),
                            "anchor_date" to F.day(java.time.LocalDate.now()), "day_of_month" to F.i(1),
                            "automatic_booking" to F.b(false),
                            "note" to F.s("Automatisch gesammelte Rundungsdifferenzen"),
                            "icon_name" to F.s("arrow.up.right.circle.fill"), "icon_color_hex" to F.s(Repository.BRAND_HEX),
                            "sort_order" to F.i(store.all(Table.SAVINGS_GOALS, householdId).size),
                            "is_archived" to F.b(false), "skipped_occurrences" to F.s(""),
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

            for (tx in store.all(Table.TRANSACTIONS, householdId)) {
                if (tx.isDeleted()) continue
                val contributionKey = tx.str("round_up_contribution_id")?.lowercase()
                fun removeContribution() {
                    if (contributionKey != null) {
                        store.delete(Table.CONTRIBUTIONS, contributionKey)
                        store.put(Table.TRANSACTIONS, tx + ("round_up_contribution_id" to F.nul))
                        changed++
                    }
                }
                if (tx.str("type") != "expense" || tx.str("savings_goal_id") != null) {
                    removeContribution(); continue
                }
                val original = tx.dec("round_up_original_amount") ?: tx.dec("amount") ?: continue
                if (original.signum() <= 0) continue
                val rounded = original.setScale(0, RoundingMode.UP)
                val difference = rounded - original
                var current = tx
                val newOriginal = if (difference.signum() > 0) original else null
                if ((tx.dec("amount") ?: BigDecimal.ZERO).compareTo(rounded) != 0 ||
                    (tx.dec("round_up_original_amount")?.compareTo(newOriginal ?: BigDecimal(-1)) ?: if (newOriginal == null) 0 else 1) != 0
                ) {
                    current = current + ("amount" to F.n(rounded)) + ("round_up_original_amount" to F.n(newOriginal))
                    store.put(Table.TRANSACTIONS, current)
                    changed++
                }
                if (difference.signum() <= 0) {
                    removeContribution(); continue
                }
                val reserveKey = reserve()
                val note = "Aufrundung für ${tx.str("title").orEmpty()}"
                val existing = contributionKey?.let { store.get(Table.CONTRIBUTIONS, it) }
                if (existing != null) {
                    val same = (existing.dec("amount") ?: BigDecimal.ZERO).compareTo(difference) == 0 &&
                        existing.str("booked_at") == tx.str("booked_at") && existing.str("note") == note &&
                        existing.str("savings_goal_id")?.lowercase() == reserveKey
                    if (!same) {
                        store.put(
                            Table.CONTRIBUTIONS,
                            existing + ("amount" to F.n(difference)) + ("booked_at" to (tx["booked_at"] ?: F.nul)) +
                                ("note" to F.s(note)) + ("savings_goal_id" to F.s(reserveKey)),
                        )
                        changed++
                    }
                } else {
                    val id = F.key(UUID.randomUUID())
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
    }
    return changed
}
