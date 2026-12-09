package de.pasukistudio.elyrabudget.data

import de.pasukistudio.elyrabudget.Texts
import java.text.Collator
import java.util.Locale

/**
 * Wie iOS (`FixedCost.inDisplayOrder`) nach Name, Zahlen nach ihrem Wert, bei gleichem Namen nach ID.
 * Die Anlagezeit taugt nicht als Reihenfolge: Eine Sicherung behält sie nur auf die Sekunde.
 */
fun fixedCostsInDisplayOrder(costs: List<FixedCost>, locale: Locale = Texts.locale): List<FixedCost> {
    val collator = Collator.getInstance(locale).apply { strength = Collator.TERTIARY }
    return costs.sortedWith { a, b ->
        val byName = compareNames(a.title, b.title, collator)
        if (byName != 0) byName else a.id.compareTo(b.id)
    }
}

private val parts = Regex("\\d+|\\D+")

private fun compareNames(first: String, second: String, collator: Collator): Int {
    val a = parts.findAll(first).map { it.value }.toList()
    val b = parts.findAll(second).map { it.value }.toList()
    for ((x, y) in a.zip(b)) {
        val result = if (x[0].isDigit() && y[0].isDigit()) x.toBigInteger().compareTo(y.toBigInteger()) else collator.compare(x, y)
        if (result != 0) return result
    }
    return a.size.compareTo(b.size)
}
