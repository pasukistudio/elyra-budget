package de.pasukistudio.elyrabudget.data

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

/** Eine Karte der Übersicht. Die Reihenfolge der Einträge ist der Standard, [raw] die Kennung wie in iOS. */
enum class OverviewCard(val raw: String) {
    STATUS("status"),
    FIXED_COSTS("fixedCosts"),
    BUDGETS("budgets"),
    DISTRIBUTION("distribution"),
    RECENT("recent"),
    SAVINGS("savings"),
    STATISTICS("statistics"),
}

/**
 * Reihenfolge und Sichtbarkeit der Karten, als dasselbe JSON wie `OverviewCardLayout` in iOS. Unbekannte Karten fallen
 * beim Lesen weg; eine neue kommt hinter die, die im Standard vor ihr steht.
 */
class OverviewCardLayout(order: List<OverviewCard>, val hidden: Set<OverviewCard>) {
    /** Jede Karte einmal, in der gewählten Reihenfolge. */
    val order: List<OverviewCard> = completed(order)

    val visibleCards: List<OverviewCard> get() = order.filter { it !in hidden }

    fun isVisible(card: OverviewCard): Boolean = card !in hidden

    fun withVisible(card: OverviewCard, visible: Boolean) =
        OverviewCardLayout(order, if (visible) hidden - card else hidden + card)

    /** Verschiebt die Karte an Stelle [from] so, dass sie danach an Stelle [to] steht. */
    fun moved(from: Int, to: Int) =
        OverviewCardLayout(order.toMutableList().apply { add(to.coerceIn(0, size - 1), removeAt(from)) }, hidden)

    val json: String
        get() = Json.encodeToString(Stored.serializer(), Stored(order.map { it.raw }, order.filter { it in hidden }.map { it.raw }))

    override fun equals(other: Any?) = other is OverviewCardLayout && other.order == order && other.hidden == hidden
    override fun hashCode() = 31 * order.hashCode() + hidden.hashCode()

    @Serializable
    private data class Stored(val order: List<String>, val hidden: List<String>)

    companion object {
        const val STORAGE_KEY = "elyraBudget.overview.cardLayout"
        val STANDARD = OverviewCardLayout(OverviewCard.entries, emptySet())
        private val reader = Json { ignoreUnknownKeys = true }

        /** Nichts oder Unlesbares ist der Standard. */
        fun parse(json: String?): OverviewCardLayout {
            val stored = json?.let { runCatching { reader.decodeFromString(Stored.serializer(), it) }.getOrNull() } ?: return STANDARD
            fun cards(names: List<String>) = names.mapNotNull { name -> OverviewCard.entries.firstOrNull { it.raw == name } }
            return OverviewCardLayout(cards(stored.order), cards(stored.hidden).toSet())
        }

        private fun completed(cards: List<OverviewCard>): List<OverviewCard> {
            val result = cards.distinct().toMutableList()
            for ((index, card) in OverviewCard.entries.withIndex()) {
                if (card in result) continue
                val anchor = OverviewCard.entries.take(index).lastOrNull { it in result }
                result.add(if (anchor == null) 0 else result.indexOf(anchor) + 1, card)
            }
            return result
        }
    }
}
