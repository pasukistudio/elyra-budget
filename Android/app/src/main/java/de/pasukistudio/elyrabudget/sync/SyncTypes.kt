package de.pasukistudio.elyrabudget.sync

import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import de.pasukistudio.elyrabudget.data.Row
import de.pasukistudio.elyrabudget.data.Table
import kotlinx.serialization.Serializable

/** Was der Abgleich von einem Server braucht. */
interface SyncBackend {
    suspend fun householdIds(): List<String>
    /** Bereiche des Kontos mit weiteren Mitgliedern. */
    suspend fun sharedHouseholds(): Set<String> = emptySet()
    /** Ob das Teilen dieses Bereichs läuft; null für jemanden, der kein Mitglied ist. */
    suspend fun sharingStatus(household: String): SharingStatus? = null
    suspend fun sequence(household: String): Long
    suspend fun rows(table: Table, household: String, after: Long, upTo: Long): List<Row>
    suspend fun createHousehold(row: Row)
    suspend fun upsert(rows: List<Row>, table: Table)
    suspend fun markDeleted(ids: List<String>, table: Table)
    suspend fun uploadReceipt(data: ByteArray, path: String)
    suspend fun downloadReceipt(path: String): ByteArray?
    suspend fun deleteReceipts(paths: List<String>)
    /**
     * Serverzeit der letzten Änderung (`updated_at`) dieser Zeilen, nach ID. Zeilen,
     * die der Server nicht hat, fehlen im Ergebnis.
     */
    suspend fun versions(ids: List<String>, table: Table): Map<String, String>
    suspend fun accountRow(table: AccountTable): Row?
    suspend fun saveAccountRow(values: Map<String, String>, table: AccountTable)

    /**
     * Die Wahl der Person zu Reihenfolge und Archiv je Bereich (`user_area_prefs`, nur die eigenen Zeilen).
     * Null, wenn es die Tabelle auf dem Server nicht gibt.
     */
    suspend fun areaPrefs(): List<Row>? = null

    /** Schreibt die Wahl (je Zeile `household_id`, `sort_order`, `is_archived`); false, wenn es die Tabelle nicht gibt. */
    suspend fun saveAreaPrefs(rows: List<Row>): Boolean = false

    /**
     * Die Währung je Bereich (Schlüssel des Bereichs zu Code). Null, wenn der Server die Spalte noch nicht hat;
     * dann behält die App, was sie hat.
     */
    suspend fun areaCurrencies(): Map<String, String>? = null

    /** Schreibt die Währung eines Bereichs; der Server erlaubt es nur dem Besitzer. */
    suspend fun saveAreaCurrency(code: String, household: String): AreaCurrencyWrite = AreaCurrencyWrite.UNAVAILABLE

    /**
     * `id`, `spending_limit` und `limit_history` der Budgets in den Bereichen des Kontos.
     * Null, wenn der Server die Spalte des Verlaufs noch nicht hat.
     */
    suspend fun limitHistories(): List<Row>? = null

    /** Schreibt nur diese Spalte eines Budgets. */
    suspend fun saveLimitHistory(history: String, budget: String) {}
}

/** Was der Server zum Schreiben der Währung eines Bereichs sagte. */
enum class AreaCurrencyWrite {
    SAVED,

    /** Der Server lässt nur den Besitzer ändern. */
    NOT_OWNER,

    /** Der Server hat die Spalte noch nicht oder ist gerade nicht zu fragen. */
    UNAVAILABLE,
}

/** Wie eine Person einen Bereich sortiert und archiviert; wie `AreaPref` in iOS. */
@Serializable
data class AreaPref(val sortOrder: Int, val isArchived: Boolean) {
    companion object {
        val UNSET = AreaPref(0, false)
    }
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
    /** Reihenfolge und Archiv je Bereich beim letzten Abgleich. */
    var areaPrefs: MutableMap<String, AreaPref>? = null,
    /** Fehlt die Tabelle auf dem Server, fragt der Abgleich erst danach wieder (Millisekunden). */
    var areaPrefsRetry: Long? = null,
    /** Die Währung je Bereich beim letzten Abgleich. */
    var areaCurrencies: MutableMap<String, String>? = null,
    /** Fehlt die Spalte auf dem Server, fragt der Abgleich erst danach wieder (Millisekunden). */
    var areaCurrencyRetry: Long? = null,
    /** Fehlt die Spalte der Limits früherer Monate auf dem Server, fragt der Abgleich erst danach wieder (Millisekunden). */
    var limitHistoryRetry: Long? = null,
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
        /** "tabelle/zeile" zu `updated_at` der Zeile, wie der Server sie zuletzt zeigte. */
        val versions: MutableMap<String, String> = mutableMapOf(),
        /** "tabelle/zeile" zu dem Zeitpunkt (Millisekunden), an dem dieses Gerät eine noch nicht hochgeladene Änderung zuerst bemerkte, etwa offline. */
        val changedAt: MutableMap<String, Long> = mutableMapOf(),
        /** Auf diesem Gerät behalten, aber nicht mehr abgleichen, bis der Server den Bereich wieder nennt. */
        var detached: Boolean = false,
        /**
         * Der nächste Abgleich holt den Bereich erst wie beim ersten Kontakt (Server vor Gerät). Der übrige
         * Stand bleibt bis dahin liegen: Scheitert der Abgleich, weiß das Gerät weiter, wem der Bereich gehört.
         */
        var pullFirst: Boolean = false,
        /**
         * Mit [pullFirst] nach einem Kontowechsel: was das Gerät direkt danach von den Zeilen des Kontos
         * hatte ("tabelle/zeile" zu Fingerabdruck). Was später davon abweicht, hat die Person geändert
         * oder gelöscht und darf dem ersten Holen nicht zum Opfer fallen.
         */
        var switched: MutableMap<String, String>? = null,
        /** Die Belege dieser Zeilen, die damals auf dem Gerät waren. */
        var switchedReceipts: MutableMap<String, String>? = null,
        /** Die Archivdaten der Budgets sind einmal von vorn geholt; vorher stand der Zähler schon dahinter. */
        var hasArchiveDates: Boolean = false,
        /** `paused_periods` und `is_hidden` der Budgets sind da; vorher fehlen sie an Zeilen hinter dem Zähler. */
        var hasBudgetEnds: Boolean = false,
        /** Ebenso die Ratenzahlungen. */
        var hasPlans: Boolean = false,
        /** Die Person hat bestätigt, dass bis zu so viele Löschungen auf einmal zum Server dürfen; der nächste Upload verbraucht es. */
        var allowedDeletions: Int? = null,
        /**
         * Nach einem Backup-Import: was die Sicherung enthielt ("tabelle/zeile") und wann (Millisekunden). Was
         * davon das Konto vorher gelöscht hat, kommt mit dem nächsten Upload zurück.
         */
        var imported: Set<String>? = null,
        var importedAt: Long? = null,
    )
}

data class LostArea(val id: String, val name: String)

/** Ein Bereich, dessen Upload anhält, weil er auf einmal viel löschen würde; die Person entscheidet. */
data class HeldDeletions(val id: String, val name: String, val count: Int)

data class SyncReport(
    var uploaded: Int = 0,
    var deletedRemotely: Int = 0,
    var received: Int = 0,
    val problems: MutableList<String> = mutableListOf(),
    val lostAreas: MutableList<LostArea> = mutableListOf(),
    val heldDeletions: MutableList<HeldDeletions> = mutableListOf(),
    /** Belege, die der Server nicht annimmt; sie bleiben auf dem Gerät. */
    var skippedReceipts: Int = 0,
    /** Lokale Änderungen, die nicht hochgeladen wurden, weil der Server eine neuere Fassung hat. */
    var supersededLocally: Int = 0,
    /** Geteilte Bereiche, die für dieses Konto pausieren und so bleiben, wie sie sind. Kein Fehler: Der Abgleich nach der Pause holt es nach. */
    val pausedAreas: MutableMap<String, SharingStatus> = mutableMapOf(),
    /** Bereiche, deren Abgleich in diesem Durchgang gescheitert ist. */
    val failedAreas: MutableSet<String> = mutableSetOf(),
)

/** Der Server nimmt diese Datei nicht, etwa weil der Bereich keinen Platz für Belege mehr hat. */
class ReceiptRefused : Exception(Texts.s(R.string.sync_receipt_refused))

/** Belegdateien auf dem Gerät. */
interface ReceiptFiles {
    fun read(path: String): ByteArray?
    /** Legt eine vom Server geholte Datei ab; Quellen, die nur lesen, ignorieren sie. */
    fun write(path: String, data: ByteArray) {}
}

object ReceiptPath {
    /** Der Name aus dem letzten Teil des Pfades; null, wenn er nicht gültig ist. */
    fun filename(path: String): String? {
        val last = path.split("/").lastOrNull() ?: return null
        val name = runCatching { String(java.util.Base64.getUrlDecoder().decode(last), Charsets.UTF_8) }.getOrNull()
            ?: return null
        return name.takeIf { it.isNotEmpty() && !it.contains("/") && it != ".." && it != "." }
    }

    /**
     * Eine Zeile darf nur auf eine Datei in ihrem eigenen Ordner zeigen
     * ("Bereich/Buchung/Name"), sonst würde sie Belege einer anderen Buchung oder
     * eines anderen Bereichs holen.
     */
    fun belongs(path: String, household: String, transaction: String): Boolean {
        val parts = path.split("/")
        if (parts.size != 3) return false
        return parts[0] == household.lowercase() && parts[1] == transaction.lowercase() && filename(path) != null
    }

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

class TooManyDeletions(val household: String, val name: String, val count: Int) :
    Exception(Texts.s(R.string.sync_too_many_deletions, name, count))

class HouseholdBelongsToSomeoneElse :
    Exception(Texts.s(R.string.sync_area_taken))
