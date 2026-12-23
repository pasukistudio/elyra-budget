package de.pasukistudio.elyrabudget.data

import java.time.LocalDate
import java.util.UUID

/** Dateinamen von Belegen wie `TransactionReceiptService` in iOS: `<UUID>-Beleg-<Tag>.jpg`, bei einer Datei mit ihrem Namen. */
object ReceiptName {
    private val prefix = Regex("^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}-?")

    /** Ein neuer Name. Die Endung folgt dem Inhalt, denn ein Bild wird beim Verkleinern zu JPEG. */
    fun make(original: String?, extension: String, today: LocalDate = LocalDate.now(), id: UUID = UUID.randomUUID()): String {
        val base = original?.substringAfterLast('/')?.substringBeforeLast('.')?.filterNot { it.isISOControl() || it == '\\' }?.trim()?.take(60)
        return "$id-${base?.ifEmpty { null } ?: "Beleg-$today"}.$extension"
    }

    /** Der Name ohne die ID davor; ältere Belege heißen nur nach ihr und zeigen [fallback]. */
    fun display(filename: String?, fallback: String): String {
        val rest = filename?.replace(prefix, "").orEmpty()
        return if (rest.isEmpty() || rest.startsWith(".")) fallback + rest else rest
    }
}
