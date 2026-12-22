package de.pasukistudio.elyrabudget.capture

import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.Json
import java.io.File
import java.io.IOException
import java.math.BigDecimal
import java.math.RoundingMode
import java.time.Instant
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.OffsetDateTime
import java.time.ZoneId
import java.util.UUID
import kotlin.math.abs

/**
 * Zahlungen von außen, die noch niemand angesehen hat, in einer Datei der App. Nichts davon ist eine Buchung.
 * Jede App kann hierher schicken, deshalb ist die Zahl der wartenden Einträge begrenzt.
 */
class PaymentQueue(private val file: File) {
    /** Die Werte schon geprüft und gekürzt ([PaymentInput]); Zeiten in Millisekunden. */
    @Serializable
    data class Entry(
        val id: String = UUID.randomUUID().toString(),
        val amount: String? = null,
        val merchant: String? = null,
        val card: String? = null,
        val paidAt: Long,
        val received: Long,
    ) {
        /** Die Automation hat für eine Zahlung zweimal ausgelöst. Zwei echte liegen weiter auseinander. */
        fun repeats(other: Entry): Boolean = amount != null && amount == other.amount && merchant == other.merchant &&
            card == other.card && abs(received - other.received) < REPEAT_MS
    }

    /** Älteste zuerst. Wirft, wenn die Datei da, aber nicht lesbar ist, damit sie nicht überschrieben wird. */
    @Synchronized
    fun entries(): List<Entry> {
        if (!file.exists()) return emptyList()
        return try {
            json.decodeFromString(serializer, file.readText())
        } catch (error: IllegalArgumentException) {
            throw IOException("Vorgemerkte Zahlungen nicht lesbar", error)
        }
    }

    /** Falsch für eine Wiederholung und wenn schon [MAX_WAITING] warten; dann wird nichts abgelegt. */
    @Synchronized
    fun append(entry: Entry): Boolean {
        val all = entries()
        if (all.size >= MAX_WAITING || all.any(entry::repeats)) return false
        write(all + entry)
        return true
    }

    @Synchronized
    fun remove(id: String) {
        val all = entries()
        if (all.any { it.id == id }) write(all.filter { it.id != id })
    }

    private fun write(entries: List<Entry>) {
        file.parentFile?.mkdirs()
        val temp = File(file.path + ".tmp")
        temp.writeText(json.encodeToString(serializer, entries))
        if (!temp.renameTo(file)) throw IOException("Vorgemerkte Zahlungen nicht gespeichert")
    }

    companion object {
        const val MAX_WAITING = 20
        private const val REPEAT_MS = 10_000L
        private val json = Json { ignoreUnknownKeys = true }
        private val serializer = ListSerializer(Entry.serializer())
    }
}

/**
 * Prüft, was eine fremde App schickt. Nur Text und Zahlen, von beidem wenig; unsichtbare Zeichen fallen weg, damit
 * eine Mitteilung nichts anderes vorgeben kann, als sie sagt.
 */
object PaymentInput {
    const val AMOUNT = "amount"
    const val MERCHANT = "merchant"
    const val CARD = "card"
    const val DATE = "date"

    private const val MAX_RAW = 500
    private const val MAX_AMOUNT = 32
    private const val MAX_MERCHANT = 80
    private const val MAX_CARD = 40
    private const val DAY_MS = 86_400_000L

    /** Null, wenn die Angaben nicht zu einer Zahlung passen: falsche Art, zu lang oder weder Betrag noch Händler. */
    fun entry(values: Map<String, Any?>, now: Long = System.currentTimeMillis(), zone: ZoneId = ZoneId.systemDefault()): PaymentQueue.Entry? {
        for (value in values.values) when (value) {
            null, is Number -> Unit
            is String -> if (value.length > MAX_RAW) return null
            else -> return null
        }
        val amount = when (val raw = values[AMOUNT]) {
            // Automations-Apps schicken „12.5“ gern als Zahl; als Text wäre 1.234 sonst ein Tausender.
            is Number -> number(raw) ?: return null
            is String -> clean(raw).also { if (it.length > MAX_AMOUNT) return null }
            else -> ""
        }
        val merchant = clean(values[MERCHANT]?.toString().orEmpty()).shortened(MAX_MERCHANT)
        if (amount.isEmpty() && merchant.isEmpty()) return null
        return PaymentQueue.Entry(
            amount = amount.ifEmpty { null },
            merchant = merchant.ifEmpty { null },
            card = clean(values[CARD]?.toString().orEmpty()).shortened(MAX_CARD).ifEmpty { null },
            paidAt = paidAt(values[DATE], now, zone),
            received = now,
        )
    }

    private fun number(value: Number): String? = value.toString().toBigDecimalOrNull()
        ?.takeIf { it.abs() < BigDecimal("1000000000000") }
        ?.setScale(2, RoundingMode.HALF_UP)?.toPlainString()

    /** Ohne Steuer- und Richtungszeichen, Leerraum zu einem Zeichen. */
    fun clean(text: String): String = text
        .map { if (it.isWhitespace() || it.isISOControl()) ' ' else it }
        .filter { it.category != CharCategory.FORMAT && it.category != CharCategory.PRIVATE_USE }
        .joinToString("").replace(Regex(" {2,}"), " ").trim()

    private fun String.shortened(max: Int): String =
        if (length <= max) this else take(max).let { if (it.last().isHighSurrogate()) it.dropLast(1) else it }.trim()

    /** ISO-Datum mit oder ohne Uhrzeit, oder Sekunden bzw. Millisekunden seit 1970. Unlesbares oder Abwegiges wird zu jetzt. */
    private fun paidAt(raw: Any?, now: Long, zone: ZoneId): Long {
        val text = raw?.toString()?.trim().orEmpty()
        val millis = when {
            text.isEmpty() -> null
            raw is Number || text.all { it in '0'..'9' } -> text.toBigDecimalOrNull()?.toLong()?.let { if (it < 100_000_000_000L) it * 1000 else it }
            else -> runCatching { Instant.parse(text) }
                .recoverCatching { OffsetDateTime.parse(text).toInstant() }
                .recoverCatching { LocalDateTime.parse(text).atZone(zone).toInstant() }
                .recoverCatching { LocalDate.parse(text).atTime(12, 0).atZone(zone).toInstant() }
                .mapCatching { it.toEpochMilli() }.getOrNull()
        }
        return millis?.takeIf { it > now - 31 * DAY_MS && it < now + DAY_MS } ?: now
    }
}
