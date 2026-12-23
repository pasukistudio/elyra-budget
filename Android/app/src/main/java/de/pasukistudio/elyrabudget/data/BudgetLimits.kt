package de.pasukistudio.elyrabudget.data

import java.math.BigDecimal
import java.time.YearMonth

/**
 * Die Limits, die ein Budget hatte, wie `BudgetLimits` in iOS: `ab:limit;ab:limit` mit Monatsnummern
 * ([BudgetPauses.number]) und Beträgen mit Punkt. Ein Eintrag gilt ab seinem Monat bis zum nächsten; `0` als erster
 * Monat heißt „von Anfang an“. Ohne Eintrag für einen Monat gab es das Budget noch nicht. Leer: nichts aufgezeichnet,
 * das heutige Limit gilt für alle Monate.
 *
 * Der Server führt denselben Text (`budgets.limit_history`) und schreibt ihn selbst fort, wenn eine App, die ihn nicht
 * kennt, das Limit ändert.
 */
object BudgetLimits {
    const val COLUMN = "limit_history"

    /** [limit] ist ohne Nullen am Ende, damit gleiche Beträge gleich sind. */
    data class Entry(val from: Int, val limit: BigDecimal)

    private fun entry(from: Int, limit: BigDecimal) = Entry(from, limit.stripTrailingZeros())

    /** Unlesbare Teile fallen weg. */
    fun entries(stored: String): List<Entry> = stored.split(";").mapNotNull { part ->
        val values = part.split(":")
        if (values.size != 2) return@mapNotNull null
        val from = values[0].toIntOrNull() ?: return@mapNotNull null
        val limit = values[1].toBigDecimalOrNull() ?: return@mapNotNull null
        entry(from, limit)
    }.sortedBy { it.from }

    fun text(entries: List<Entry>): String = entries.joinToString(";") { "${it.from}:${it.limit.toPlainString()}" }

    /** Der Verlauf eines Budgets, das in diesem Monat angelegt wurde. */
    fun starting(limit: BigDecimal, month: Int): String = text(listOf(entry(month, limit)))

    /**
     * Vermerkt, dass [new] ab [month] gilt. Ein Eintrag dieses Monats wird ersetzt, nie gestrichen, damit eine
     * zurückgenommene Änderung gegen den Eintrag gewinnt, den ein anderes Gerät noch hat.
     */
    fun recording(new: BigDecimal, old: BigDecimal, month: Int, stored: String): String {
        val entries = entries(stored).ifEmpty { listOf(entry(0, old)) }.toMutableList()
        val last = entries.last()
        if (last.limit.compareTo(new) == 0) return text(entries)
        if (last.from >= month) entries[entries.lastIndex] = entry(last.from, new) else entries += entry(month, new)
        return text(entries)
    }

    /** Der Verlauf nach einer Änderung des Limits; ohne Änderung bleibt er, wie er ist. */
    fun changing(stored: String, old: BigDecimal, new: BigDecimal, month: Int): String =
        if (old.compareTo(new) == 0) stored else recording(new, old, month, stored)

    /**
     * Beide Verläufe in einem. Bei einem Monat, den beide kennen, zählt der Server. Ein Verlauf ohne `0` stammt von der
     * App, die das Budget angelegt hat: Hat eine Seite keinen solchen Eintrag, hat auch das Ergebnis keinen. Die andere
     * hielt das Budget nur für ein altes, wie der Server, wenn der erste Verlauf vor einer Änderung nicht ankam. Sonst
     * weiß die Seite am besten, was vor der ersten Änderung galt, die die frühere aufgezeichnet hat.
     */
    fun merged(server: String, local: String): String {
        val theirs = entries(server)
        val ours = entries(local)
        if (theirs.isEmpty()) return local
        if (ours.isEmpty() || ours == theirs) return server

        val theirFirst = theirs.firstOrNull { it.from > 0 }?.from ?: Int.MAX_VALUE
        val ourFirst = ours.firstOrNull { it.from > 0 }?.from ?: Int.MAX_VALUE
        val isNew = theirs.first().from > 0 || ours.first().from > 0
        val result = if (isNew) mutableListOf() else (if (ourFirst < theirFirst) ours else theirs).filter { it.from == 0 }.toMutableList()
        val known = theirs.map { it.from }.toSet()
        val all = theirs.filter { it.from > 0 } + ours.filter { it.from > 0 && it.from !in known }
        for (entry in all.sortedBy { it.from }) {
            // Nur wir kennen ihn, und er sagt nichts Neues.
            if (entry.from !in known && result.lastOrNull()?.limit == entry.limit) continue
            result += entry
        }
        return if (result == theirs) server else text(result)
    }

    /** Ob es das Budget in [month] schon gab; im laufenden Monat und danach immer. */
    fun exists(month: YearMonth, history: String, now: YearMonth): Boolean {
        val first = entries(history).firstOrNull() ?: return true
        if (first.from <= 0) return true
        return BudgetPauses.number(month) >= first.from || month >= now
    }

    /** Das Limit eines Monats: ab dem laufenden [current], davor laut Verlauf, vor dem ersten Eintrag keines. */
    fun limit(month: YearMonth, history: String, current: BigDecimal, now: YearMonth): BigDecimal {
        val entries = entries(history)
        if (entries.isEmpty() || month >= now) return current
        val number = BudgetPauses.number(month)
        val found = entries.lastOrNull { it.from <= number }?.limit ?: return BigDecimal.ZERO
        return found.setScale(maxOf(2, found.scale()))
    }
}
