package de.pasukistudio.elyrabudget.sync

import de.pasukistudio.elyrabudget.data.Row
import de.pasukistudio.elyrabudget.data.Table
import kotlinx.serialization.Serializable

/** Was der Abgleich von einem Server braucht. */
interface SyncBackend {
    suspend fun householdIds(): List<String>
    suspend fun sequence(household: String): Long
    suspend fun rows(table: Table, household: String, after: Long, upTo: Long): List<Row>
    suspend fun createHousehold(row: Row)
    suspend fun upsert(rows: List<Row>, table: Table)
    suspend fun markDeleted(ids: List<String>, table: Table)
    suspend fun uploadReceipt(data: ByteArray, path: String)
    suspend fun downloadReceipt(path: String): ByteArray?
    suspend fun deleteReceipts(paths: List<String>)
    suspend fun accountRow(table: AccountTable): Row?
    suspend fun saveAccountRow(values: Map<String, String>, table: AccountTable)
}

/** Einstellungen, die dem Konto folgen. Alles andere bleibt auf dem Gerät. */
enum class AccountTable(val raw: String, val columns: List<String>) {
    PROFILES("profiles", listOf("display_name")),
    USER_SETTINGS("user_settings", listOf(
        "appearance", "accent_color", "custom_accent_hex",
        // Die Spalte gibt es auf dem Server seit Anfang an.
        "currency",
    )),
}

/** Was dieses Gerät vom Server weiß. */
@Serializable
data class SyncState(
    val households: MutableMap<String, HouseholdState> = mutableMapOf(),
    /** Einstellungen des Kontos beim letzten Abgleich, nach Tabelle und Spalte. */
    var account: MutableMap<String, Map<String, String>> = mutableMapOf(),
) {
    @Serializable
    data class HouseholdState(
        var cursor: Long = 0,
        /** "tabelle/zeile" zu einem Fingerabdruck des zuletzt abgeglichenen Stands. */
        val fingerprints: MutableMap<String, String> = mutableMapOf(),
        /** Buchung zu dem Belegpfad, den der Server hat. */
        val receipts: MutableMap<String, String> = mutableMapOf(),
        /** Pfade, die sich nicht hochladen lassen; sie werden nicht bei jedem Abgleich erneut versucht. */
        val unsendable: MutableSet<String> = mutableSetOf(),
        /** Auf diesem Gerät behalten, aber nicht mehr abgleichen, bis der Server den Bereich wieder nennt. */
        var detached: Boolean = false,
    )
}

data class LostArea(val id: String, val name: String)

data class SyncReport(
    var uploaded: Int = 0,
    var deletedRemotely: Int = 0,
    var received: Int = 0,
    val problems: MutableList<String> = mutableListOf(),
    val lostAreas: MutableList<LostArea> = mutableListOf(),
    /** Belege, die der Server nicht annimmt; sie bleiben auf dem Gerät. */
    var skippedReceipts: Int = 0,
)

/** Der Server nimmt diese Datei nicht, etwa weil der Bereich keinen Platz für Belege mehr hat. */
class ReceiptRefused : Exception("Der Beleg wurde nicht angenommen.")

/** Belegdateien auf dem Gerät. */
interface ReceiptFiles {
    fun read(path: String): ByteArray?
}

object ReceiptPath {
    const val COLUMN = "receipt_path"
    const val SIZE_LIMIT = 2 * 1024 * 1024

    /** "Bereich/Buchung/Name"; der Name ist base64url, Speicherpfade vertragen nicht jedes Zeichen. */
    fun make(household: String, transaction: String, filename: String): String {
        val name = java.util.Base64.getUrlEncoder().withoutPadding().encodeToString(filename.toByteArray())
        return "${household.lowercase()}/${transaction.lowercase()}/$name"
    }

    fun contentType(data: ByteArray): String = when {
        data.size > 1 && data[0] == 0xFF.toByte() && data[1] == 0xD8.toByte() -> "image/jpeg"
        data.size > 3 && data[0] == 0x25.toByte() && data[1] == 0x50.toByte() -> "application/pdf"
        data.size > 3 && data[0] == 0x89.toByte() && data[1] == 0x50.toByte() -> "image/png"
        else -> "application/octet-stream"
    }
}

class SyncException(message: String) : Exception(message)

class TooManyDeletions(household: String, count: Int) :
    Exception("Abgleich von „$household“ angehalten: $count Einträge würden auf einmal gelöscht.")

class HouseholdBelongsToSomeoneElse :
    Exception("Dieser Bereich wurde schon von jemand anderem angelegt. Lass dir einen Einladungscode geben und tritt bei.")
