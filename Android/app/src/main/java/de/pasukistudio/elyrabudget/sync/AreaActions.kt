package de.pasukistudio.elyrabudget.sync

import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import de.pasukistudio.elyrabudget.AppViewModel
import de.pasukistudio.elyrabudget.data.Household
import de.pasukistudio.elyrabudget.data.RowStore
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.contentsOf
import de.pasukistudio.elyrabudget.data.isPermanentArea
import de.pasukistudio.elyrabudget.data.removeHousehold
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

/** Wege zum Teilen, Verlassen und Löschen von Bereichen; alle gehen über den Abgleich-Sperre. */
class AreaActions(private val vm: AppViewModel) {
    private val api get() = SharingApi(vm.backend)
    private val me: String? get() = vm.auth.session?.userId

    fun message(error: Throwable): String = when (error) {
        is java.io.IOException -> Texts.s(R.string.sync_no_connection)
        else -> SharingText.problem(error.message ?: error.javaClass.simpleName)
    }

    /** Leer für einen Bereich, den das Konto noch nicht hat. */
    suspend fun members(household: String): List<AreaMember> = withContext(Dispatchers.IO) {
        api.members(household, me ?: throw SyncException(Texts.s(R.string.sync_not_signed_in)))
    }

    /** Name und Währung des Bereichs hinter einem vollständigen Code; null, wenn es nichts zu zeigen gibt. */
    suspend fun invitationPreview(code: String): InvitationPreview? = withContext(Dispatchers.IO) { api.invitationPreview(code) }

    suspend fun status(household: String): AccountAreaStatus = withContext(Dispatchers.IO) { api.status(household, me) }

    suspend fun invite(household: String): String = withContext(Dispatchers.IO) {
        // Ein archivierter Bereich wird nicht eingeladen (wie iOS `canInvite`).
        if (vm.store.get(Table.HOUSEHOLDS, household)?.let(Household::of)?.isArchived == true) throw SyncException(archivedNotShareable)
        // Der Bereich muss vorher auf dem Server sein, und der Abgleich sendet auch den Namen.
        Invitation.afterUpload(household, sync = { vm.syncNow() }, households = { vm.backend.householdIds() }, create = vm.backend::createInvitation)
    }

    /**
     * Wie [invite], aber null, wenn der Server dafür Pro im Konto verlangt: kein Fehler, sondern der Anlass für
     * den Hinweis auf Pro.
     */
    suspend fun inviteUnlessProIsNeeded(household: String): String? = unlessProIsNeeded(
        create = { invite(household) }, status = { vm.backend.sharingStatus(household) },
    )

    suspend fun revokeInvitations(household: String) = withContext(Dispatchers.IO) {
        vm.backend.revokeInvitations(household)
    }

    suspend fun remove(member: AreaMember, household: String) = withContext(Dispatchers.IO) {
        api.remove(member.id, household)
    }

    suspend fun handOver(member: AreaMember, household: String) = withContext(Dispatchers.IO) {
        api.handOver(household, member.id)
    }

    /** Bereich verlassen: erst senden, was noch offen ist, dann austreten, dann vom Gerät nehmen. */
    suspend fun leave(me: AreaMember, household: String) = withContext(Dispatchers.IO) {
        val user = vm.auth.session?.userId ?: throw SyncException(Texts.s(R.string.sync_not_signed_in))
        leaveArea(
            household, vm.syncLock,
            sync = { vm.syncNow() },
            unsent = { AccountSwitch.unsentIn(vm.store, vm.loadState(user).households[household], household) },
            paused = { isPaused(household) },
            remove = {
                api.remove(me.id, household)
                forgetLocked(household)
            },
        )
        dropFromReport(household)
    }

    /** Ob das Teilen für dieses Konto pausiert; ohne Antwort gilt es als laufend. */
    private suspend fun isPaused(household: String): Boolean = try {
        vm.backend.sharingStatus(household)?.canSync == false
    } catch (error: CancellationException) {
        throw error
    } catch (error: Exception) {
        false
    }

    /** Löscht den Bereich für alle (im Konto) und danach auf dem Gerät. */
    suspend fun deleteEverywhere(household: String) = withContext(Dispatchers.IO) {
        requireNotPermanent(household)
        vm.syncLock.withLock { api.deleteInAccount(household) }
        forget(household)
    }

    /** „Auf diesem Gerät behalten“: Der Bereich bleibt, wird aber nicht mehr abgeglichen. */
    suspend fun keepOnDevice(household: String) = withContext(Dispatchers.IO) {
        val user = me ?: return@withContext
        vm.syncLock.withLock {
            val state = vm.loadState(user)
            state.households[household]?.detached = true
            vm.saveState(user, state)
        }
        dropFromReport(household)
    }

    /** „Vom Gerät löschen“; „Persönlich“ nie. */
    suspend fun deleteLostFromDevice(household: String) = withContext(Dispatchers.IO) {
        requireNotPermanent(household)
        forget(household)
    }

    fun contents(household: String) = vm.repo.contentsOf(household)

    fun isPermanent(household: String): Boolean {
        val all = vm.snapshot.value.households
        val area = all.firstOrNull { it.id == household } ?: return false
        return isPermanentArea(area, all)
    }

    private fun requireNotPermanent(household: String) {
        if (isPermanent(household)) throw SyncException(Texts.s(R.string.sync_personal_permanent))
    }

    /** Nimmt den Bereich und sein Gedächtnis vom Gerät, im Gleichschritt, damit nichts als gelöscht gilt. */
    private suspend fun forget(household: String) {
        vm.syncLock.withLock { forgetLocked(household) }
        dropFromReport(household)
    }

    /** Der Aufrufer hält die Abgleich-Sperre. */
    private fun forgetLocked(household: String) {
        val user = me
        val paths = vm.repo.removeHousehold(household)
        paths.forEach { vm.receipts.remove(it) }
        if (user != null) {
            val state = vm.loadState(user)
            state.households.remove(household)
            vm.saveState(user, state)
        }
        vm.repo.ensureDefaultHousehold()
    }

    private fun dropFromReport(household: String) {
        vm.status.update { status ->
            val remaining = status.lostAreaList.filter { it.id != household }
            status.copy(lostAreaList = remaining, lostAreas = remaining.map { it.name })
        }
    }
}

/** Text, wenn zu einem archivierten Bereich eingeladen werden soll. */
val archivedNotShareable: String get() = Texts.s(R.string.sync_archived_not_shareable)

/** Wer wieder einem Bereich beitritt, bekommt ihn neu: der alte Abgleichstand dieses Bereichs wird vergessen (wie iOS `join`). */
fun SyncState.forgettingHousehold(household: String): SyncState {
    households.remove(household.lowercase())
    return this
}

/** Null heißt: Der Server verlangt Pro (iOS `HouseholdInvitation.unlessProIsNeeded`). */
suspend fun unlessProIsNeeded(create: suspend () -> String, status: suspend () -> SharingStatus?): String? = try {
    create()
} catch (refusal: HttpFailure) {
    if (!refusal.isAccessRefusal) throw refusal
    val known = try {
        status()
    } catch (error: kotlinx.coroutines.CancellationException) {
        throw error
    } catch (error: Exception) {
        null
    }
    if (known?.refusesInvitations() == true) null else throw refusal
}

/**
 * Verlässt den Bereich nur, wenn alles aus ihm im Konto ist: Mit dem Austritt geht die Kopie vom Gerät, und
 * Ungesendetes wäre verloren. Ausnahme ist eine Pause des Teilens, dort lässt sich nichts senden, und der
 * Dialog sagt es. [remove] läuft unter [lock], damit kein Abgleich dazwischenkommt.
 */
suspend fun leaveArea(
    household: String,
    lock: Mutex,
    sync: suspend () -> SyncReport?,
    unsent: () -> Boolean,
    paused: suspend () -> Boolean,
    remove: suspend () -> Unit,
) {
    fun SyncReport.held() = heldDeletions.any { it.id == household }
    fun SyncReport.completed() = household !in failedAreas && !held() && household !in pausedAreas
    var report = sync()
    // Das Holen am Ende kann selbst etwas zu senden hinterlassen, etwa den Termin einer anderswo gelöschten
    // Rate. Ein weiterer Abgleich schickt es; mehr als einer wird es nicht.
    if (report?.completed() == true && lock.withLock { unsent() }) report = sync()
    lock.withLock {
        val sent = report != null && report.completed() && !unsent()
        if (!sent && report?.pausedAreas?.containsKey(household) != true && !paused()) {
            val held = report?.held() == true
            throw SyncException(Texts.s(if (held) R.string.sync_leave_held else R.string.sync_leave_unsent))
        }
        remove()
    }
}

/**
 * Folgt einer Einladung. Wer den Bereich schon hier hat, behält den Abgleichstand: Sonst gälte der nächste
 * Abgleich als erster Kontakt und überschriebe Ungesendetes. Allen anderen wird er neu geholt.
 */
suspend fun joinArea(
    lock: Mutex,
    store: RowStore,
    memberships: suspend () -> List<String>,
    accept: suspend () -> String,
    load: () -> SyncState,
    save: (SyncState) -> Unit,
) = lock.withLock {
    val before = memberships().map { it.lowercase() }
    val household = accept().lowercase()
    val state = load()
    if (household in before && household in state.households && store.get(Table.HOUSEHOLDS, household) != null) {
        throw SyncException(Texts.s(R.string.sync_already_member))
    }
    save(state.forgettingHousehold(household))
}
