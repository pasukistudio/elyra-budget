package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.sync.Backend
import de.pasukistudio.elyrabudget.sync.LiveChanges
import de.pasukistudio.elyrabudget.sync.RealtimeProtocol
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.CancellationException
import android.app.Application
import android.net.Uri
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import de.pasukistudio.elyrabudget.data.LocalStore
import de.pasukistudio.elyrabudget.data.ReceiptStore
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.id
import de.pasukistudio.elyrabudget.data.str
import de.pasukistudio.elyrabudget.data.Repository
import de.pasukistudio.elyrabudget.data.Snapshot
import de.pasukistudio.elyrabudget.data.BackupService
import de.pasukistudio.elyrabudget.sync.AccountSwitch
import de.pasukistudio.elyrabudget.sync.AuthService
import de.pasukistudio.elyrabudget.sync.SharingMemory
import de.pasukistudio.elyrabudget.sync.SharingStatusStore
import de.pasukistudio.elyrabudget.sync.SupabaseBackend
import de.pasukistudio.elyrabudget.sync.SyncEngine
import de.pasukistudio.elyrabudget.sync.SyncReport
import de.pasukistudio.elyrabudget.sync.SyncState
import de.pasukistudio.elyrabudget.sync.deleteAccountWithFiles
import de.pasukistudio.elyrabudget.sync.forgettingHousehold
import de.pasukistudio.elyrabudget.sync.leaveDeletedAccount
import de.pasukistudio.elyrabudget.sync.noteImport
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.FlowPreview
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.debounce
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.flow.launchIn
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.onEach
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import java.io.File
import java.time.YearMonth

/** Wie iOS `LiveSync`: kurz nach einer Änderung und sonst in diesem Abstand. */
private const val SYNC_SETTLE_MS = 800L
private const val SYNC_INTERVAL_MS = 15_000L
/** Wartezeit, bevor der Live-Kanal neu aufgebaut wird. */
private const val LIVE_RETRY_MS = 10_000L

/** Was die Oberfläche über den Abgleich anzeigt. */
data class SyncStatus(
    val running: Boolean = false,
    val lastSuccess: Long? = null,
    val problems: List<String> = emptyList(),
    val lostAreas: List<String> = emptyList(),
    val lostAreaList: List<de.pasukistudio.elyrabudget.sync.LostArea> = emptyList(),
    val heldDeletions: List<de.pasukistudio.elyrabudget.sync.HeldDeletions> = emptyList(),
)

class AppViewModel(app: Application) : AndroidViewModel(app) {
    val store = LocalStore(app)
    val settings = AppSettings(app)
    val receipts = ReceiptStore(app)
    /** Für Belege, die mit ihrer Buchung umziehen: Bis die Buchung sie nennt, räumt sie niemand weg. */
    private val movedReceipts = object : de.pasukistudio.elyrabudget.sync.ReceiptFiles {
        override fun read(path: String) = receipts.read(path)
        override fun write(path: String, data: ByteArray) {
            pendingReceipts.add(path)
            receipts.write(path, data)
        }
    }
    val repo = Repository(store, newAreaCurrency = { settings.values.value.currency }, receipts = movedReceipts)
    val auth = AuthService(app)
    internal val backend = SupabaseBackend(auth)
    /** Der Stand der geteilten Bereiche für die Hinweise zu Pro und Pause. */
    internal val sharing = SharingStatusStore(
        account = { auth.session?.userId }, sharedHouseholds = { backend.sharedHouseholds() },
        status = { backend.sharingStatus(it) }, memory = SharingMemory(app),
    )
    internal val syncLock = Mutex()
    private val json = Json { ignoreUnknownKeys = true }

    init {
        // Einmalig, vor allem anderen: Bereiche früherer Versionen übernehmen die bisherige Währung der Person.
        runCatching { settings.migrateAreaCurrency(store) }
        // Verwaiste Belegdateien vom letzten Lauf aufräumen.
        viewModelScope.launch(Dispatchers.IO) { syncLock.withLock { runCatching { pruneReceipts() } } }
    }

    val snapshot: StateFlow<Snapshot> = MutableStateFlow(Snapshot()).also { flow ->
        store.version.map { repo.snapshot() }.onEach { flow.value = it }.launchIn(viewModelScope)
    }

    /** Null heißt: alle Bereiche. */
    val selectedHousehold = MutableStateFlow<String?>(null)
    val month = MutableStateFlow(YearMonth.now())
    /** Der einzelne Tag, den die Buchungen zeigen; er liegt immer in `month`. */
    val selectedDay = MutableStateFlow<java.time.LocalDate?>(null)

    /** Zeigt einen Monat; ein gewählter Tag in einem anderen Monat fällt weg. */
    fun showMonth(value: YearMonth) = show(shownPeriod.withMonth(value))

    /** Wählt einen Tag (und seinen Monat) oder hebt die Wahl auf. */
    fun showDay(value: java.time.LocalDate?) = show(shownPeriod.withDay(value))

    private val shownPeriod get() = de.pasukistudio.elyrabudget.ui.ShownPeriod(month.value, selectedDay.value)
    private fun show(period: de.pasukistudio.elyrabudget.ui.ShownPeriod) {
        selectedDay.value = period.day
        month.value = period.month
    }
    val session = MutableStateFlow(auth.session)
    val status = MutableStateFlow(SyncStatus(lastSuccess = settings.lastSync.takeIf { auth.session != null }))
    val message = MutableStateFlow<String?>(null)

    /**
     * Pro-Zustand. Der Abrechnungsteil setzt ihn; bis dahin ist er aus.
     * Funktionen, die Pro brauchen, rufen `requirePro`, und das Fenster zum Kaufen
     * beobachtet `paywallFeature`.
     */
    val isPro = MutableStateFlow(false)
    val paywallFeature = MutableStateFlow<String?>(null)

    /** Google Play: Käufe, Wiederherstellen und der Stand, der `isPro` setzt. */
    val billing = de.pasukistudio.elyrabudget.pro.ProBilling(app, viewModelScope, isPro)

    /** Eben Gelöschtes oder von Hand Gebuchtes, kurz zum Zurücknehmen angeboten. */
    val undo = de.pasukistudio.elyrabudget.ui.BookingUndo(viewModelScope, staysOpen = {
        app.getSystemService(android.view.accessibility.AccessibilityManager::class.java)?.isTouchExplorationEnabled == true
    })

    /** Teilen, Verlassen und Löschen von Bereichen. */
    val areas = de.pasukistudio.elyrabudget.sync.AreaActions(this)

    /** Führt `action` aus, wenn Pro frei ist; sonst öffnet es das Kaufen-Fenster mit dem Funktionsnamen. */
    fun requirePro(feature: String, action: () -> Unit) {
        if (isPro.value) action() else paywallFeature.value = feature
    }

    /** Wird nach der Rückkehr aus dem Browser gesetzt, wenn die Anmeldung fehlschlug. */
    val authError = MutableStateFlow<String?>(null)

    private var started = false

    @OptIn(FlowPreview::class)
    fun start() {
        if (started) return
        started = true
        de.pasukistudio.elyrabudget.notify.Notifier.attach(getApplication())
        de.pasukistudio.elyrabudget.notify.NotificationScheduler.observe(getApplication(), viewModelScope, snapshot, isPro, settings)
        billing.start()
        viewModelScope.launch(Dispatchers.IO) {
            if (auth.session == null) {
                repo.ensureDefaultHousehold()
                repo.ensureAtLeastOneActiveHousehold()
                repo.runAutomations()
            } else {
                syncNow(initial = true)
            }
        }
        // Nach jeder lokalen Änderung kurz warten, dann abgleichen (Takt wie iOS `LiveSync`).
        store.version.drop(1).debounce(SYNC_SETTLE_MS).onEach {
            if (auth.session != null && settings.autoSync) syncNow() else noteChangesNow()
        }.launchIn(viewModelScope)
        // Das Intervall läuft nur, solange die App zu sehen ist; im Hintergrund kostet es sonst Akku.
        viewModelScope.launch {
            visible.collectLatest { active ->
                if (!active) return@collectLatest
                coroutineScope {
                    launch { listenForServerChanges() }
                    // Deckt verpasste Meldungen und einen nicht erreichbaren Live-Kanal ab.
                    while (true) {
                        delay(SYNC_INTERVAL_MS)
                        if (auth.session != null && settings.autoSync) syncNow()
                    }
                }
            }
        }
    }

    private val liveChanges by lazy {
        LiveChanges(AuthService.defaultClient(), RealtimeProtocol.url(Backend.URL, Backend.KEY))
    }

    /** Gleicht kurz nach einer Meldung des Servers ab, solange angemeldet und „Automatisch abgleichen“ an ist. */
    private suspend fun listenForServerChanges() = coroutineScope {
        val signals = Channel<Unit>(Channel.CONFLATED)
        launch {
            for (signal in signals) {
                // Mehrere Meldungen hintereinander werden ein Abgleich.
                delay(SYNC_SETTLE_MS)
                if (auth.session != null && settings.autoSync) syncNow()
            }
        }
        while (true) {
            val user = auth.session?.userId
            if (user != null && settings.autoSync) {
                try {
                    liveChanges.listen(
                        token = { auth.accessToken() },
                        wanted = { auth.session?.userId == user && settings.autoSync },
                        changed = { signals.trySend(Unit) },
                    )
                } catch (error: CancellationException) {
                    throw error
                } catch (error: Exception) {
                    android.util.Log.w("LiveSync", "Live-Abgleich nicht verfügbar", error)
                }
            }
            delay(LIVE_RETRY_MS)
        }
    }

    private val visible = MutableStateFlow(false)

    /** Die App wird verlassen: wie iOS noch einmal hochladen. */
    fun syncOnBackground() {
        if (!started) return
        visible.value = false
        if (auth.session != null && settings.autoSync) viewModelScope.launch { syncNow() }
    }

    // MARK: - Abgleich

    internal fun stateFile(user: String) = File(getApplication<Application>().filesDir, "sync-state-$user.json")

    /** Konten, deren Abgleichstand auf dem Gerät liegt. */
    private fun syncedAccounts(): List<String> = getApplication<Application>().filesDir.list().orEmpty()
        .filter { it.startsWith("sync-state-") && it.endsWith(".json") }
        .map { it.removePrefix("sync-state-").removeSuffix(".json") }

    internal fun loadState(user: String): SyncState =
        runCatching { json.decodeFromString<SyncState>(stateFile(user).readText()) }.getOrDefault(SyncState())

    internal fun saveState(user: String, state: SyncState) {
        val file = stateFile(user)
        val temp = File(file.parentFile, file.name + ".tmp")
        temp.writeText(json.encodeToString(SyncState.serializer(), state))
        temp.renameTo(file)
    }

    /**
     * Datiert lokale Änderungen ohne Netz, etwa bei ausgeschaltetem „Automatisch
     * abgleichen“: Eine ältere Änderung überschreibt so keine neuere Zeile eines
     * anderen Geräts. Nur Bereiche, die schon abgeglichen wurden, kommen vor.
     */
    private suspend fun noteChangesNow() = withContext(Dispatchers.IO) {
        val user = auth.session?.userId ?: return@withContext
        if (!stateFile(user).exists()) return@withContext
        // Läuft gerade ein Abgleich, datiert er selbst.
        if (!syncLock.tryLock()) return@withContext
        try {
            runCatching {
                SyncEngine(store, backend, settings, receipts, loadState(user)) { saveState(user, it) }.noteChanges()
            }
        } finally {
            syncLock.unlock()
        }
    }

    /** Gleicht jetzt ab. Gibt es kein Konto, werden nur fällige Buchungen gebucht. */
    suspend fun syncNow(initial: Boolean = false): SyncReport? = withContext(Dispatchers.IO) {
        val user = auth.session?.userId
        if (user == null) {
            repo.runAutomations()
            return@withContext null
        }
        syncLock.withLock {
            status.update { it.copy(running = true) }
            try {
                if (!prepareStoreFor(user)) {
                    // Die Person entscheidet erst, was mit den Daten des anderen Kontos geschieht.
                    status.update { it.copy(running = false) }
                    return@withLock null
                }
                val engine = SyncEngine(store, backend, settings, receipts, loadState(user)) { saveState(user, it) }
                var report = engine.sync()
                // Neue Buchungen entstehen erst mit dem Stand des Servers, sonst doppelt.
                if (repo.runAutomations() > 0) report = engine.sync()
                repo.ensureDefaultHousehold()
                repo.ensureAtLeastOneActiveHousehold()
                pruneReceipts()
                if (report.problems.isEmpty()) {
                    de.pasukistudio.elyrabudget.notify.Notifier.syncRecovered()
                } else {
                    de.pasukistudio.elyrabudget.notify.Notifier.syncFailed(report.problems.first())
                }
                status.value = SyncStatus(
                    running = false,
                    lastSuccess = if (report.problems.isEmpty()) System.currentTimeMillis() else status.value.lastSuccess,
                    problems = report.problems,
                    lostAreas = report.lostAreas.map { it.name },
                    lostAreaList = report.lostAreas.toList(),
                    heldDeletions = report.heldDeletions.toList(),
                )
                settings.lastSync = status.value.lastSuccess
                sharing.note(report.pausedAreas)
                // Fragt selten, siehe dort. Der Abgleich wartet nicht darauf.
                viewModelScope.launch { sharing.refresh() }
                report
            } catch (error: Exception) {
                if (error is kotlinx.coroutines.CancellationException) throw error
                status.value = status.value.copy(running = false, problems = listOf(describe(error)))
                de.pasukistudio.elyrabudget.notify.Notifier.syncFailed(describe(error))
                if (auth.session == null) session.value = null
                null
            }
        }
    }

    /** Die angehaltenen Löschungen eines Bereichs sind gewollt; der nächste Abgleich schickt sie. */
    suspend fun allowDeletions(household: String, count: Int) = settleHeldDeletions(household) { state ->
        SyncEngine.allowDeletions(state, household, count)
    }

    /** Die Löschungen waren nicht gewollt: Was hier fehlt, kommt aus dem Konto zurück. */
    suspend fun restoreMissing(household: String) = settleHeldDeletions(household) { state ->
        SyncEngine.restoreMissing(store, state, household)
    }

    private suspend fun settleHeldDeletions(household: String, change: (SyncState) -> Unit) {
        val user = auth.session?.userId ?: return
        withContext(Dispatchers.IO) {
            // Ein laufender Abgleich schreibt seinen eigenen Stand zurück, also warten.
            syncLock.withLock {
                val state = loadState(user)
                change(state)
                saveState(user, state)
            }
        }
        status.update { it.copy(heldDeletions = it.heldDeletions.filter { held -> held.id != household }) }
        syncNow()
    }

    /** Leert Zeilen, Belege und den Abgleichstand des bisherigen und des neuen Kontos (Rückkehr zu einem Konto beginnt von vorn). */
    private fun clearDevice(owner: String?, user: String) {
        AccountSwitch.clearDevice(
            clearStore = { store.clear() },
            clearReceipts = { receipts.clear() },
            forgetSyncStates = {
                owner?.let { stateFile(it).delete() }
                stateFile(user).delete()
            },
        )
    }

    /**
     * Nach „Backup importieren“ bei angemeldetem Konto (der Aufrufer hält [syncLock]). Bereiche des Kontos, die
     * die Sicherung nicht enthält, gelten sonst als „hier gelöscht“ und kämen nie zurück; sie kommen aus dem Konto
     * neu (wie beim Übernehmen). Stammt die Sicherung aus einem anderen Konto, hat sie ein eigenes „Persönlich“,
     * und das Konto hat schon eins: Beide werden eins, sonst läge danach ein zweites im Konto.
     * Danach wird der Import vermerkt, damit der nächste Abgleich auch Gelöschtes zurückholt; für jedes Konto, das
     * dieses Gerät kennt, denn auch abgemeldet lässt sich eine Sicherung einspielen.
     */
    internal suspend fun settleAfterRestore() {
        auth.session?.userId?.let { joinRestoredAreas(it) }
        val now = System.currentTimeMillis()
        for (account in syncedAccounts()) {
            // Der Import selbst ist gelungen, ein Fehler hier meldet ihn nicht als gescheitert.
            runCatching { saveState(account, loadState(account).apply { noteImport(store, now) }) }
                .onFailure { android.util.Log.e("Backup", "Import nicht für den Abgleich vermerkt", it) }
        }
    }

    private suspend fun joinRestoredAreas(user: String) {
        if (stateFile(user).exists()) {
            val local = store.all(Table.HOUSEHOLDS).map { it.str("id").orEmpty() }.toSet()
            saveState(user, de.pasukistudio.elyrabudget.sync.AccountTakeover.forgetting(loadState(user), local))
        }
        runCatching { de.pasukistudio.elyrabudget.sync.mergeLocalPersonalIntoAccount(repo, backend, receipts) }
    }

    /** Offene Frage nach einem Kontowechsel mit ungesendeten Daten; der Abgleich wartet darauf. */
    val switchQuestion = MutableStateFlow<de.pasukistudio.elyrabudget.sync.AccountSwitch.Question?>(null)

    /**
     * Vor dem ersten Abgleich eines Kontos: Gehört der Speicher einem anderen
     * Konto, wird er geleert (die Daten liegen dort auf dem Server). Ist darin
     * etwas, das für das alte Konto nicht hochgeladen war, wird nichts entfernt,
     * bis die Person entschieden hat. Gibt false zurück, wenn der Abgleich warten muss.
     */
    private suspend fun prepareStoreFor(user: String): Boolean {
        val owner = settings.dataOwner
        if (owner != null && owner != user) {
            val unsent = AccountSwitch.unsentRows(store, loadState(owner))
            val local = store.all(Table.HOUSEHOLDS).map { it.str("id").orEmpty() }.toSet()
            val decision = AccountSwitch.decide(
                owner, user, unsent,
                hasLocalData = AccountSwitch.hasLocalData(store),
                knowsAccount = stateFile(user).exists(),
                foreignAreas = AccountSwitch.foreignAreas(local, loadState(owner).households.keys, loadState(user).households.keys).isNotEmpty(),
            )
            if (decision.holdsSync) {
                switchQuestion.value = AccountSwitch.Question(user, decision.unsent)
                return false
            }
            clearDevice(owner, user)
        } else if (owner == null) {
            // Wie iOS: Ein „Persönlich“ des Kontos und das hiesige werden eins, auch wenn hier noch nichts
            // angelegt ist. Hat das Konto keins, bleibt das hiesige und geht mit hoch.
            de.pasukistudio.elyrabudget.sync.mergeLocalPersonalIntoAccount(repo, backend, receipts)
        }
        switchQuestion.value = null
        settings.dataOwner = user
        return true
    }

    /**
     * „Gerät zurücksetzen“: erst die Sicherung schreiben, dann leeren. Scheitert die
     * Sicherung, bleibt alles wie es ist. Gibt den Ort der Sicherung zurück.
     */
    fun resetDeviceForSwitch(done: (Result<String>) -> Unit) {
        viewModelScope.launch {
            val result = runCatching {
                withContext(Dispatchers.IO) {
                    syncLock.withLock {
                        val user = auth.session?.userId ?: error(Texts.s(R.string.system_error_not_signed_in))
                        // Die Sicherung muss alle Belege enthalten, bevor das Gerät geleert wird.
                        if (ensureReceiptsLocal() > 0) error(Texts.s(R.string.system_error_receipts_missing))
                        val data = BackupService(store, receipts, settings).export()
                        val file = AccountSwitch.writeBackup(
                            File(getApplication<Application>().filesDir, "Sicherungen"),
                            java.time.LocalDateTime.now(), data,
                        )
                        clearDevice(settings.dataOwner, user)
                        settings.dataOwner = user
                        switchQuestion.value = null
                        file.absolutePath
                    }
                }
            }.mapFailure()
            if (result.isSuccess) syncNow()
            done(result)
        }
    }

    /** Ergebnis der letzten Übernahme; die Oberfläche zeigt es einmal und setzt es zurück. */
    val takeoverResult = MutableStateFlow<de.pasukistudio.elyrabudget.sync.AccountTakeover.Result?>(null)

    /**
     * „Daten übernehmen“: Die Daten des Geräts gehen als Kopie ins neue Konto. Bereiche des
     * bisherigen Kontos bekommen neue IDs, Bereiche, die dem neuen Konto schon gehören, werden
     * nicht kopiert. Scheitert etwas (auch die Frage an den Server), bleibt alles wie es ist
     * und die Frage offen; ein Wiederholen ergibt dasselbe.
     */
    fun keepDataForSwitch(done: (Result<de.pasukistudio.elyrabudget.sync.AccountTakeover.Result>) -> Unit) {
        viewModelScope.launch {
            val result = runCatching {
                withContext(Dispatchers.IO) {
                    syncLock.withLock {
                        val user = auth.session?.userId ?: error(Texts.s(R.string.system_error_not_signed_in))
                        val owner = settings.dataOwner ?: error(Texts.s(R.string.system_error_no_previous_account))
                        ensureReceiptsLocal()
                        val (outcome, state) = de.pasukistudio.elyrabudget.sync.AccountTakeover.takeOver(
                            repo, backend, receipts, user,
                            old = loadState(owner),
                            target = loadState(user),
                            accounts = syncedAccounts() + owner + user,
                        ) { saveState(user, it) }
                        saveState(user, state)
                        settings.dataOwner = user
                        switchQuestion.value = null
                        outcome
                    }
                }
            }.mapFailure()
            result.onSuccess { outcome ->
                outcome.renamed[selectedHousehold.value]?.let { selectedHousehold.value = it }
                // Die Kopie kann im „Persönlich“ des Kontos aufgegangen sein: Dann gibt es ihre Kennung nicht mehr.
                if (store.all(Table.HOUSEHOLDS).none { it.id() == selectedHousehold.value }) selectedHousehold.value = null
                takeoverResult.value = outcome
                syncNow()
            }
            done(result)
        }
    }

    /** „Abbrechen“: wieder abmelden. Die Daten bleiben auf dem Gerät, ihr Besitzer auch. */
    fun cancelSwitch() {
        switchQuestion.value = null
        signOut()
    }

    private fun describe(error: Throwable): String = when (error) {
        is java.io.IOException -> Texts.s(R.string.system_error_no_connection)
        else -> error.message ?: error.javaClass.simpleName
    }

    // MARK: - Belege

    /** Der Beleg zu einem Serverpfad: erst vom Gerät, sonst vom Server (und dann gemerkt). */
    suspend fun loadReceipt(household: String, transaction: String, path: String): ByteArray? = withContext(Dispatchers.IO) {
        // Nur eine Datei im Ordner dieser Buchung, nie die einer fremden.
        if (!de.pasukistudio.elyrabudget.sync.ReceiptPath.belongs(path, household, transaction)) return@withContext null
        receipts.read(path) ?: runCatching { backend.downloadReceipt(path) }.getOrNull()?.also { receipts.write(path, it) }
    }

    /**
     * Holt fehlende Belege aufs Gerät, damit Sicherung, Zurücksetzen und Übernehmen sie sehen.
     * Gibt die Zahl der Belege zurück, die wegen fehlender Verbindung fehlen; ohne Konto ist es 0.
     */
    suspend fun ensureReceiptsLocal(): Int = withContext(Dispatchers.IO) {
        if (auth.session == null) 0
        else de.pasukistudio.elyrabudget.sync.SyncEngine.fetchMissingReceipts(store, backend, receipts)
    }

    /** Neue Belege, die noch in einem offenen Editor liegen und noch keine Buchung nennt. */
    private val pendingReceipts: MutableSet<String> = java.util.concurrent.ConcurrentHashMap.newKeySet()

    /** Löscht die Belegdatei, sobald kein Abgleich mehr läuft, der sie noch hochladen könnte. */
    fun releaseReceipt(path: String?) {
        if (path == null) return
        viewModelScope.launch(Dispatchers.IO) {
            syncLock.withLock {
                // Eine zurückgeholte Buchung kann ihn inzwischen wieder nennen.
                if (store.all(Table.TRANSACTIONS).none { it.str("receipt_path") == path }) receipts.remove(path)
            }
        }
    }

    /** Ein Beleg, der nicht gespeichert wurde (ersetzt, entfernt oder Editor ohne Speichern verlassen). */
    fun discardReceipt(path: String) {
        pendingReceipts.remove(path)
        releaseReceipt(path)
    }

    /** Die Buchung nennt den Beleg jetzt. */
    fun keepReceipt(path: String?) {
        if (path != null) pendingReceipts.remove(path)
    }

    /** Löscht eine Buchung samt Belegdatei; das Ergebnis holt `repo.restoreTransaction` zurück. */
    fun deleteTransaction(id: String): de.pasukistudio.elyrabudget.data.DeletedTransaction? {
        val deleted = repo.deleteTransaction(id)
        releaseReceipt(deleted?.row?.str("receipt_path"))
        return deleted
    }

    /** Räumt Belegdateien auf, die keine Buchung mehr nennt. Der Aufrufer hält den Abgleichsschloss. */
    internal fun pruneReceipts() {
        val referenced = store.all(Table.TRANSACTIONS).mapNotNull { it.str("receipt_path") }.toSet()
        receipts.prune(referenced, pendingReceipts)
    }

    /** Legt einen neuen Beleg lokal ab und gibt den Serverpfad zurück; hochgeladen wird beim Abgleich. */
    fun addReceipt(household: String, transaction: String, raw: ByteArray, name: String? = null): String? {
        val data = ReceiptStore.prepare(raw) ?: return null
        val extension = when (de.pasukistudio.elyrabudget.sync.ReceiptPath.contentType(data)) {
            "application/pdf" -> "pdf"
            "image/png" -> "png"
            else -> "jpg"
        }
        val path = de.pasukistudio.elyrabudget.sync.ReceiptPath.make(
            household, transaction, de.pasukistudio.elyrabudget.data.ReceiptName.make(name, extension),
        )
        receipts.write(path, data)
        pendingReceipts.add(path)
        return path
    }

    // MARK: - Konto

    fun requestCode(email: String, done: (Result<Unit>) -> Unit) {
        viewModelScope.launch {
            done(runCatching { auth.requestCode(email) }.map { }.mapFailure())
        }
    }

    fun verifyCode(email: String, code: String, done: (Result<Unit>) -> Unit) {
        viewModelScope.launch {
            val result = runCatching { auth.verifyCode(email, code) }.map { }.mapFailure()
            if (result.isSuccess) afterSignIn()
            done(result)
        }
    }

    fun oauthUri(provider: String): Uri = auth.oauthUrl(provider)

    fun handleCallback(uri: Uri) {
        viewModelScope.launch {
            runCatching { auth.completeOAuth(uri) }
                .onSuccess { afterSignIn() }
                .onFailure { authError.value = describe(it) }
        }
    }

    private fun <T> Result<T>.mapFailure(): Result<T> =
        exceptionOrNull()?.let { Result.failure(Exception(describe(it))) } ?: this

    private fun afterSignIn() {
        session.value = auth.session
        viewModelScope.launch { syncNow(initial = true) }
    }

    fun signOut() {
        viewModelScope.launch {
            auth.signOut()
            session.value = null
            sharing.clear()
            switchQuestion.value = null
            status.value = SyncStatus()
            settings.lastSync = null
        }
    }

    /** Bereiche, die beim Löschen des Kontos gefunden wurden, solange nicht klar ist, ob das Konto weg ist. */
    private val pendingDeletionFile get() = File(getApplication<Application>().filesDir, "account-deletion-pending.txt")

    fun deleteAccount(done: (Result<Unit>) -> Unit) {
        viewModelScope.launch {
            val result = runCatching {
                withContext(Dispatchers.IO) {
                    syncLock.withLock {
                        // Erst das Konto (nichts davor ist unumkehrbar), danach die Dateien.
                        deleteAccountWithFiles(
                            households = backend::soleMemberHouseholds,
                            remembered = { runCatching { pendingDeletionFile.readLines().filter { it.isNotBlank() } }.getOrDefault(emptyList()) },
                            remember = { list ->
                                if (list.isEmpty()) pendingDeletionFile.delete() else pendingDeletionFile.writeText(list.joinToString("\n"))
                            },
                            deleteAccount = backend::deleteAccount,
                            deleteFiles = backend::deleteReceiptsOf,
                            finish = backend::finishAccountDeletion,
                            log = { android.util.Log.w("AppViewModel", it) },
                        )
                    }
                }
                val user = auth.session?.userId
                // Die Daten auf dem Gerät bleiben (wie iOS); nur das Konto und sein Abgleichstand gehen.
                leaveDeletedAccount(
                    forgetSyncState = { user?.let { stateFile(it).delete() } },
                    signOut = { auth.signOut() },
                    forgetDataOwner = { settings.dataOwner = null },
                )
                session.value = null
                sharing.clear()
                status.value = SyncStatus()
            settings.lastSync = null
            }.mapFailure()
            done(result)
        }
    }

    // MARK: - Teilen

    fun joinWithCode(code: String, done: (Result<Unit>) -> Unit) {
        viewModelScope.launch {
            val result = runCatching {
                val household = backend.acceptInvitation(code)
                // Wer vorher Mitglied war, bekommt den Bereich neu.
                auth.session?.userId?.let { user -> saveState(user, loadState(user).forgettingHousehold(household)) }
            }.map { }.mapFailure()
            if (result.isSuccess) syncNow()
            done(result)
        }
    }

    fun createInvitation(household: String, done: (Result<String>) -> Unit) {
        viewModelScope.launch {
            done(runCatching {
                de.pasukistudio.elyrabudget.sync.Invitation.afterUpload(
                    household, sync = { syncNow() }, households = { backend.householdIds() }, create = backend::createInvitation,
                )
            }.mapFailure())
        }
    }

    /** Für den Knopf „Jetzt abgleichen“. */
    fun viewModelScopeSync() { viewModelScope.launch { syncNow() } }

    fun syncOnForeground() {
        if (!started) return
        visible.value = true
        de.pasukistudio.elyrabudget.notify.NotificationScheduler.onForeground()
        billing.start()
        viewModelScope.launch { syncNow() }
    }
}
