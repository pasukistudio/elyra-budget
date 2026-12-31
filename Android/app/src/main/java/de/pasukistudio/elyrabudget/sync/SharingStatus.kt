package de.pasukistudio.elyrabudget.sync

import android.content.Context
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import de.pasukistudio.elyrabudget.data.F
import de.pasukistudio.elyrabudget.data.Row
import de.pasukistudio.elyrabudget.data.bool
import de.pasukistudio.elyrabudget.data.str
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.update
import java.time.Instant

/** Was der Server über das Teilen eines Bereichs sagt (`sharing_status`, iOS `SharingStatus`). */
data class SharingStatus(
    val state: State,
    val shared: Boolean = true,
    /** Ob die Prüfung überhaupt eingeschaltet ist. Solange nicht, sieht die Person nichts davon. */
    val enforced: Boolean = true,
    /** Ob dieses Konto den Bereich jetzt abgleichen darf; wer ihn verwaltet, darf immer. */
    val canSync: Boolean = true,
    val openUntil: Instant? = null,
    val daysLeft: Int? = null,
    /** Das späteste „Pro bis“ aller Mitglieder; `Instant.MAX` für „Für immer“. */
    val proUntil: Instant? = null,
    val myProUntil: Instant? = null,
) {
    enum class State { ACTIVE, GRACE, PAUSED }

    /** Ohne Pro bei der Person, die den Bereich verwaltet, lehnt der Server neue Einladungen ab. */
    fun refusesInvitations(now: Instant = Instant.now()): Boolean = enforced && (myProUntil ?: Instant.MIN) <= now

    companion object {
        /** Null, wenn die Antwort nicht zu lesen ist. */
        fun of(row: Row): SharingStatus? {
            return SharingStatus(
                state = when (row.str("state")) {
                    "active" -> State.ACTIVE
                    "grace" -> State.GRACE
                    "paused" -> State.PAUSED
                    else -> return null
                },
                shared = row.bool("shared") ?: return null,
                enforced = row.bool("enforced") ?: return null,
                canSync = row.bool("can_sync") ?: return null,
                openUntil = time(row.str("open_until")),
                daysLeft = row.str("days_left")?.toIntOrNull(),
                proUntil = time(row.str("pro_until")),
                myProUntil = time(row.str("my_pro_until")),
            )
        }

        private fun time(text: String?): Instant? = when (text) {
            "infinity" -> Instant.MAX
            "-infinity" -> Instant.MIN
            else -> F.instant(text)
        }
    }
}

/** Was den Mitgliedern eines geteilten Bereichs zu sagen ist (iOS `SharingNotice`). */
sealed interface SharingNotice {
    data class Grace(val daysLeft: Int, val hadPro: Boolean) : SharingNotice
    data class Paused(val canSync: Boolean) : SharingNotice

    /** Beim letzten Blick dieses Geräts war es noch pausiert. */
    data object Resumed : SharingNotice

    val text: String
        get() = when (this) {
            is Grace -> when {
                daysLeft <= 1 -> Texts.s(if (hadPro) R.string.settings_grace_expired_tomorrow else R.string.settings_grace_nobody_tomorrow)
                else -> Texts.n(if (hadPro) R.plurals.settings_grace_expired_days else R.plurals.settings_grace_nobody_days, daysLeft)
            }
            is Paused -> Texts.s(R.string.settings_sharing_paused)
            Resumed -> Texts.s(R.string.settings_sharing_resumed)
        }

    val detail: String?
        get() = when (this) {
            is Grace -> Texts.s(R.string.settings_grace_detail)
            is Paused -> Texts.s(if (canSync) R.string.settings_paused_owner_detail else R.string.settings_paused_member_detail)
            Resumed -> null
        }

    val offersPro: Boolean get() = this != Resumed

    companion object {
        fun of(status: SharingStatus, wasPaused: Boolean): SharingNotice? {
            if (!status.enforced || !status.shared) return null
            return when (status.state) {
                SharingStatus.State.PAUSED -> Paused(status.canSync)
                SharingStatus.State.GRACE -> Grace(status.daysLeft ?: 0, hadPro = status.proUntil != null)
                SharingStatus.State.ACTIVE -> if (wasPaused) Resumed else null
            }
        }
    }
}

/**
 * Der Stand der geteilten Bereiche für die Hinweise (iOS `SharingStatusStore`). Er wird ab und zu
 * gefragt, nicht bei jedem Abgleich; ein Fehler lässt stehen, was bekannt war.
 */
class SharingStatusStore(
    private val account: () -> String?,
    private val sharedHouseholds: suspend () -> Set<String>,
    private val status: suspend (String) -> SharingStatus?,
    private val memory: Memory,
    private val now: () -> Instant = Instant::now,
) {
    /** Was einen Neustart überdauert. */
    interface Memory {
        /** Bereiche, die dieses Gerät als pausiert gezeigt hat, um zu sagen, wenn es weitergeht. */
        var paused: Set<String>

        /** Bereich und der Fristhinweis, der dort geschlossen wurde. */
        var dismissed: Map<String, String>
    }

    data class Known(
        val statuses: Map<String, SharingStatus> = emptyMap(),
        val paused: Set<String> = emptySet(),
        val dismissed: Map<String, String> = emptyMap(),
    ) {
        fun notice(household: String): SharingNotice? = statuses[household]?.let { SharingNotice.of(it, household in paused) }

        /**
         * Der Hinweis auf der Übersicht: wenn die Frist beginnt, noch einmal in ihren letzten zwei Tagen und
         * wenn das Teilen weitergeht. Die Pause selbst steht nur beim Bereich und im Konto.
         */
        fun overviewNotice(household: String): SharingNotice? = when (val notice = notice(household)) {
            is SharingNotice.Grace -> notice.takeIf { dismissed[household] != graceMark(household) }
            SharingNotice.Resumed -> notice
            is SharingNotice.Paused, null -> null
        }

        /** Ein anderes Enddatum ist eine andere Frist; die letzten zwei Tage zählen neu. */
        internal fun graceMark(household: String): String {
            val status = statuses[household]
            val late = (status?.daysLeft ?: 0) <= 2
            return "${status?.openUntil?.epochSecond ?: 0}|${if (late) 2 else 1}"
        }
    }

    private val _known = MutableStateFlow(Known(paused = memory.paused, dismissed = memory.dismissed))
    val known: StateFlow<Known> = _known
    private var user: String? = null
    private var checked: Instant? = null

    /** Solange es nichts zu sagen gibt, reicht einmal je Stunde. */
    private val interval: Long
        get() = if (_known.value.statuses.values.any { SharingNotice.of(it, wasPaused = false) != null }) 600 else 3_600

    suspend fun refresh(force: Boolean = false) {
        val account = account()
        if (account == null) {
            clear()
            return
        }
        if (user != account) clear()
        user = account
        val before = checked
        if (!force && before != null && now().epochSecond - before.epochSecond < interval) return
        // Vor den Anfragen gesetzt, damit mehrere Aufrufer nur einmal fragen.
        checked = now()
        try {
            val result = mutableMapOf<String, SharingStatus>()
            for (household in sharedHouseholds()) status(household)?.let { result[household.lowercase()] = it }
            // Inzwischen abgemeldet oder gewechselt: nicht die Antwort dieses Kontos.
            if (this.account() != account) return
            _known.update { it.copy(statuses = result) }
            for ((household, found) in result) remember(found, household)
        } catch (error: CancellationException) {
            checked = before
            throw error
        } catch (error: Exception) {
            checked = before
        }
    }

    /** Was ein Abgleich gerade erfahren hat: die Bereiche, die für dieses Konto pausieren. */
    fun note(found: Map<String, SharingStatus>) {
        // Ein Bereich, der pausiert war, ging gerade durch: gleich wieder fragen.
        if (_known.value.statuses.any { (id, status) -> !status.canSync && id !in found }) checked = null
        for ((household, status) in found) {
            _known.update { it.copy(statuses = it.statuses + (household to status)) }
            remember(status, household)
        }
    }

    fun clear() {
        _known.update { it.copy(statuses = emptyMap()) }
        checked = null
        user = null
    }

    fun dismiss(household: String) {
        when (_known.value.notice(household)) {
            is SharingNotice.Grace -> {
                _known.update { it.copy(dismissed = it.dismissed + (household to it.graceMark(household))) }
                memory.dismissed = _known.value.dismissed
            }
            SharingNotice.Resumed -> setPaused(_known.value.paused - household)
            is SharingNotice.Paused, null -> Unit
        }
    }

    private fun remember(status: SharingStatus, household: String) {
        val paused = _known.value.paused
        when {
            !status.enforced || !status.shared -> setPaused(paused - household)
            status.state == SharingStatus.State.PAUSED -> setPaused(paused + household)
        }
    }

    private fun setPaused(value: Set<String>) {
        _known.update { it.copy(paused = value) }
        memory.paused = value
    }
}

/** Das Gedächtnis der Teilen-Hinweise auf dem Gerät. */
class SharingMemory(context: Context) : SharingStatusStore.Memory {
    private val prefs = context.getSharedPreferences("sharing_status", Context.MODE_PRIVATE)

    override var paused: Set<String>
        get() = prefs.getStringSet("paused", null).orEmpty().toSet()
        set(value) { prefs.edit().putStringSet("paused", value).apply() }

    override var dismissed: Map<String, String>
        get() = prefs.all.filterKeys { it.startsWith(DISMISSED) }.entries.associate { (key, value) -> key.removePrefix(DISMISSED) to value.toString() }
        set(value) {
            val edit = prefs.edit()
            for ((household, mark) in value) edit.putString(DISMISSED + household, mark)
            edit.apply()
        }

    private companion object {
        const val DISMISSED = "dismissed:"
    }
}
