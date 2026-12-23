package de.pasukistudio.elyrabudget.data

import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import de.pasukistudio.elyrabudget.sync.ReceiptFiles
import de.pasukistudio.elyrabudget.sync.ReceiptPath
import kotlinx.serialization.json.JsonElement
import java.math.BigDecimal
import java.math.RoundingMode
import java.time.Instant
import java.time.LocalDate
import java.time.YearMonth
import java.time.ZoneId
import java.util.UUID

/**
 * Alle Schreibzugriffe der App. Jede Zeile wird mit allen Spalten geschrieben,
 * damit der Abgleich stabile Fingerabdrücke bildet.
 */
/** Was eine Ratenzahlung neben der Rate braucht. */
data class Installment(val total: BigDecimal, val paidBeforeAmount: BigDecimal, val paidBeforeCount: Int)

class Repository(
    val store: RowStore,
    /** Die Währung eines neuen Bereichs: die eigene der Person (die App gibt sie mit; ohne Angabe Euro). */
    private val newAreaCurrency: () -> String = { Currencies.DEFAULT },
    /** Belegdateien des Geräts; nur nötig, wenn eine Buchung mit Beleg in einen anderen Bereich umzieht. */
    private val receipts: ReceiptFiles? = null,
    private val zone: () -> ZoneId = { ZoneId.systemDefault() },
) {

    // MARK: - Lesen

    fun snapshot(): Snapshot {
        val contributions = store.all(Table.CONTRIBUTIONS).map(Contribution::of).groupBy { it.goalId }
        return Snapshot(
            households = store.all(Table.HOUSEHOLDS).map(Household::of).sortedWith(compareBy({ it.sortOrder }, { it.name })),
            budgets = store.all(Table.BUDGETS).map(Budget::of).sortedWith(compareBy({ it.sortOrder }, { it.name })),
            fixedCosts = allCosts()
                // Wie iOS nach Anlegezeitpunkt; ältere Einträge ohne Angabe zuerst, dann nach Titel.
                .sortedWith(compareBy({ it.createdAt ?: Instant.EPOCH }, { it.title.lowercase() })),
            goals = store.all(Table.SAVINGS_GOALS).map { Goal.of(it, contributions[it.id()].orEmpty()) }
                .sortedWith(compareBy({ it.sortOrder }, { it.name })),
            transactions = store.all(Table.TRANSACTIONS).map(Tx::of).sortedByDescending { it.bookedAt },
            allocations = store.all(Table.ALLOCATIONS).mapNotNull { row ->
                val month = F.date(row.str("month")) ?: return@mapNotNull null
                (row.str("household_id").orEmpty() to YearMonth.from(month)) to (row.dec("amount") ?: BigDecimal.ZERO)
            }.toMap(),
        )
    }

    private fun newId(): String = F.key(UUID.randomUUID())

    /** Fixkosten und Ratenzahlungen: Für Termine und Buchungen sind sie dasselbe. */
    private fun allCosts(): List<FixedCost> = (store.all(Table.FIXED_COSTS) + store.all(Table.INSTALLMENT_PLANS)).map(FixedCost::of)

    /** Die Zeile einer Fixkoste oder Ratenzahlung mit ihrer Tabelle. */
    private fun costRow(id: String): Pair<Table, Row>? =
        listOf(Table.FIXED_COSTS, Table.INSTALLMENT_PLANS).firstNotNullOfOrNull { table -> store.get(table, id)?.let { table to it } }

    /** Merkt einen Termin als übersprungen. */
    private fun skip(costId: String, day: LocalDate) {
        val (table, row) = costRow(costId) ?: return
        store.put(table, row + ("skipped_occurrences" to F.s(Skipped.adding(row.str("skipped_occurrences").orEmpty(), day))))
    }

    private fun row(table: Table, vararg values: Pair<String, JsonElement>): Row {
        val given = values.toMap()
        return table.columns.associateWith { given[it] ?: F.nul }
    }

    /** Nur eine neue Zeile bekommt die Anlagezeit; eine ältere ohne Wert erfindet keine. */
    private fun creation(old: Row?): JsonElement = if (old == null) F.timestamp(Instant.now()) else old["created_at"] ?: F.nul

    private fun startOfDay(day: LocalDate): Instant = day.atStartOfDay(zone()).toInstant()

    /**
     * Der Zeitpunkt einer von Hand eingetragenen Buchung: heute mit Uhrzeit, sonst mittags. Trägt sie einen Termin
     * ([hasOccurrence]), eine Sekunde nach zwölf: Weiter östlich ist der Mittag eine volle Stunde am Nachmittag und
     * zählte sonst als Folgetag, siehe [OccurrenceDay.of].
     */
    private fun bookingInstant(day: LocalDate, hasOccurrence: Boolean = false): Instant =
        if (day == LocalDate.now(zone())) day.atTime(java.time.LocalTime.now(zone())).atZone(zone()).toInstant()
        else day.atTime(12, 0, if (hasOccurrence) 1 else 0).atZone(zone()).toInstant()

    // MARK: - Bereiche

    /** Der erste Start: ein Bereich „Persönlich“ bzw. „Personal“ (Gerätesprache). Gibt es schon einen, geschieht nichts. */
    fun ensureDefaultHousehold() {
        if (store.all(Table.HOUSEHOLDS).isNotEmpty()) return
        saveHousehold(null, Texts.s(R.string.data_personal_area), "person.fill", BRAND_HEX, BigDecimal.ZERO)
    }

    /**
     * Legt einen Bereich an oder ändert ihn. `currency` null lässt die Währung des Bereichs, wie sie ist; ein neuer
     * bekommt die Standardwährung. Eine andere Währung bei einem Bereich mit Inhalt wirft [AreaCurrencyLocked],
     * ohne etwas zu ändern. Gleicht `monthlyBudget` dem Standard in `existing`, hat ihn niemand angefasst: Dann bleibt,
     * was der Bereich inzwischen hat, etwa von einem anderen Gerät.
     */
    fun saveHousehold(existing: Household?, name: String, icon: String, colorHex: String, monthlyBudget: BigDecimal, currency: String? = null): String {
        val id = existing?.id ?: newId()
        val old = store.get(Table.HOUSEHOLDS, id)
        val chosen = Currencies.valid(currency)
        val oldCurrency = old?.str("currency")?.takeIf { it.isNotEmpty() }
        if (chosen != null && old != null && chosen != (oldCurrency ?: Currencies.DEFAULT)) {
            currencyLock(Household.of(old))?.let { throw AreaCurrencyLocked(it) }
        }
        val areaCurrency = chosen ?: oldCurrency ?: if (old == null) newAreaCurrency().let { Currencies.valid(it) ?: Currencies.DEFAULT } else Currencies.DEFAULT
        val storedBudget = old?.dec("standard_monthly_budget")
        val standard = if (storedBudget != null && existing != null && existing.standardMonthlyBudget.compareTo(monthlyBudget) == 0) storedBudget else monthlyBudget
        // "Persönlich" behält seinen Namen.
        val finalName = if (Household.keepsName(existing, store.all(Table.HOUSEHOLDS).map(Household::of))) existing!!.name else name.trim()
        store.put(
            Table.HOUSEHOLDS,
            row(
                Table.HOUSEHOLDS,
                "id" to F.s(id),
                "name" to F.s(finalName),
                "icon_name" to F.s(icon),
                "icon_color_hex" to F.s(colorHex),
                "sort_order" to F.i(old?.int("sort_order") ?: store.all(Table.HOUSEHOLDS).size),
                "is_archived" to F.b(old?.bool("is_archived") ?: false),
                "standard_monthly_budget" to F.n(standard),
                "green_budget_threshold" to F.i(old?.int("green_budget_threshold") ?: 70),
                "orange_budget_threshold" to F.i(old?.int("orange_budget_threshold") ?: 100),
                "round_up_enabled" to F.b(old?.bool("round_up_enabled") ?: false),
                "round_up_reserve_id" to F.s(old?.str("round_up_reserve_id")),
                "created_at" to creation(old),
            ) + ("currency" to F.s(areaCurrency)),
        )
        return id
    }

    /** Wie iOS `ensureAtLeastOneActiveGroup`: Sind alle Bereiche archiviert, ist der erste wieder aktiv. */
    fun ensureAtLeastOneActiveHousehold() {
        val households = snapshot().households
        if (households.isEmpty() || households.any { !it.isArchived }) return
        val row = store.get(Table.HOUSEHOLDS, households.first().id) ?: return
        store.put(Table.HOUSEHOLDS, row + ("is_archived" to F.b(false)))
    }

    fun archiveHousehold(id: String, archived: Boolean) {
        val old = store.get(Table.HOUSEHOLDS, id) ?: return
        if (Household.of(old).isPersonal(store.all(Table.HOUSEHOLDS).map(Household::of))) return
        store.put(Table.HOUSEHOLDS, old + ("is_archived" to F.b(archived)))
    }

    /**
     * Setzt oder entfernt das Budget eines einzelnen Monats. Ein Betrag gleich dem Standardbudget
     * wird kein Monatswert, damit der Monat dem Standard weiter folgt, wenn der sich ändert. Steht er aber schon
     * genau so da, bleibt er: Jemand hat ihn bewusst gesetzt.
     */
    fun setMonthlyBudget(household: String, month: YearMonth, amount: BigDecimal?) {
        val first = month.atDay(1)
        val id = DeterministicId.allocation(household, first)
        val standard = store.get(Table.HOUSEHOLDS, household)?.let { Household.of(it).standardMonthlyBudget }
        if (amount != null && store.get(Table.ALLOCATIONS, id)?.dec("amount")?.compareTo(amount) == 0) return
        if (amount == null || (standard != null && amount.compareTo(standard) == 0)) {
            store.delete(Table.ALLOCATIONS, id)
        } else {
            store.put(
                Table.ALLOCATIONS,
                row(
                    Table.ALLOCATIONS,
                    "id" to F.s(id),
                    "household_id" to F.s(household),
                    "month" to F.day(first),
                    "amount" to F.n(amount),
                ),
            )
        }
    }

    /**
     * Speichert, was im Blatt „Monatsbudget“ geändert wurde (iOS `saveMonthlyBudgets`): Standard und Wert eines Monats.
     * Unberührtes bleibt, wie es der Bereich jetzt hat; andere Monate ändern sich nie.
     */
    fun saveMonthlyBudget(household: String, month: YearMonth, change: MonthlyBudgetChange) = store.transaction {
        val area = store.get(Table.HOUSEHOLDS, household) ?: return@transaction
        val standard = change.standard?.max(BigDecimal.ZERO)
        if (standard != null && standard.compareTo(area.dec("standard_monthly_budget") ?: BigDecimal.ZERO) != 0) {
            store.put(Table.HOUSEHOLDS, area + ("standard_monthly_budget" to F.n(standard)))
        }
        if (change.keepsMonthValue) return@transaction
        val now = standard ?: area.dec("standard_monthly_budget") ?: BigDecimal.ZERO
        val value = change.monthValue?.max(BigDecimal.ZERO)
        setMonthlyBudget(household, month, value?.takeIf { it.compareTo(now) != 0 })
    }

    // MARK: - Budgets

    /** Ein Budget aus einer Vorlage der Einführung; es rechnet Fixkosten an wie auf iOS. */
    fun addTemplateBudget(household: String, name: String, icon: String, colorHex: String, limit: BigDecimal) =
        saveBudget(null, household, name, icon, colorHex, limit, includesFixedCosts = true, recordsStart = false)

    private fun nextBudgetPosition(household: String): Int =
        (store.all(Table.BUDGETS, household).mapNotNull { it.int("sort_order") }.maxOrNull() ?: -1) + 1

    /**
     * Ein geändertes Limit gilt ab dem laufenden Monat, frühere behalten ihres. Ein neues Budget aus dem Editor
     * ([recordsStart]) hat in den Monaten davor keines; Vorlagen der Einführung gelten wie auf iOS für alle Monate.
     */
    fun saveBudget(
        existing: Budget?, household: String, name: String, icon: String, colorHex: String, limit: BigDecimal, includesFixedCosts: Boolean,
        recordsStart: Boolean = true,
    ) {
        val id = existing?.id ?: newId()
        val old = store.get(Table.BUDGETS, id)
        val month = BudgetPauses.number(YearMonth.now(zone()))
        val saved = limit.setScale(2, java.math.RoundingMode.HALF_UP)
        val history = when {
            old != null -> BudgetLimits.changing(old.str(BudgetLimits.COLUMN).orEmpty(), old.dec("spending_limit") ?: BigDecimal.ZERO, saved, month)
            recordsStart -> BudgetLimits.starting(saved, month)
            else -> ""
        }
        store.put(
            Table.BUDGETS,
            row(
                Table.BUDGETS,
                "created_at" to creation(old),
                "id" to F.s(id),
                "household_id" to F.s(household),
                "name" to F.s(name.trim()),
                "icon_name" to F.s(icon),
                "icon_color_hex" to F.s(colorHex),
                "spending_limit" to F.n(limit),
                BudgetLimits.COLUMN to F.s(history),
                "includes_fixed_costs" to F.b(includesFixedCosts),
                "sort_order" to F.i(old?.int("sort_order") ?: nextBudgetPosition(household)),
                "is_archived" to F.b(old?.bool("is_archived") ?: false),
                "archived_at" to (old?.get("archived_at") ?: F.nul),
                // Noch nicht geholte Werte bleiben leer, sonst überschriebe der Abgleich die des Servers.
                "paused_periods" to if (old == null) F.s("") else old["paused_periods"] ?: F.nul,
                "is_hidden" to if (old == null) F.b(false) else old["is_hidden"] ?: F.nul,
            ),
        )
    }

    /** Speichert eine neue Reihenfolge; die Liste nennt die Ids von oben nach unten. */
    /** Hängt einen Beleg an eine vorhandene Buchung ohne Beleg und lässt sonst alles, wie es ist. Falsch, wenn das nicht geht. */
    fun attachReceipt(id: String, path: String): Boolean = store.transaction {
        val old = store.get(Table.TRANSACTIONS, id)
        val fits = old != null && old.str("receipt_path") == null && ReceiptPath.belongs(path, old.str("household_id").orEmpty(), id)
        if (fits) store.put(Table.TRANSACTIONS, old!! + ("receipt_path" to F.s(path)))
        fits
    }

    fun reorder(table: Table, ids: List<String>) = store.transaction {
        ids.forEachIndexed { index, id ->
            val old = store.get(table, id) ?: return@forEachIndexed
            if (old.int("sort_order") != index) store.put(table, old + ("sort_order" to F.i(index)))
        }
    }

    /** Beendet ein Budget (iOS `archive`) oder holt es zurück ([restoreBudget]). */
    fun archiveBudget(id: String, archived: Boolean, now: Instant = Instant.now()) {
        if (!archived) return restoreBudget(id, now)
        val old = store.get(Table.BUDGETS, id) ?: return
        if (old.bool("is_archived") == true) return
        val month = YearMonth.from(now.atZone(zone()))
        val bookedThisMonth = store.all(Table.TRANSACTIONS).any { row ->
            row.str("budget_id") == id && YearMonth.from(Tx.of(row).date(zone())) == month
        }
        // Ohne Buchung zählt es schon in diesem Monat nicht mehr. Die Mitte des Vormonats bleibt in jeder Zone im selben Monat.
        val end = if (bookedThisMonth) now else startOfDay(month.minusMonths(1).atDay(15))
        store.put(Table.BUDGETS, old + ("is_archived" to F.b(true)) + ("archived_at" to F.timestamp(end)))
    }

    /** Holt ein beendetes Budget ab dem laufenden Monat zurück, ans Ende der Liste; die Monate dazwischen bleiben, wie sie waren. */
    fun restoreBudget(id: String, now: Instant = Instant.now()) {
        val old = store.get(Table.BUDGETS, id) ?: return
        val hidden = old.bool("is_hidden") == true
        if (old.bool("is_archived") != true && !hidden) return
        var next = old + ("is_archived" to F.b(false)) + ("archived_at" to F.nul) + ("is_hidden" to F.b(false)) +
            ("sort_order" to F.i(nextBudgetPosition(old.str("household_id").orEmpty())))
        if (old.bool("is_archived") == true) {
            val stored = old.str("paused_periods")
            val gaps = BudgetPauses.adding(
                stored.orEmpty(),
                from = BudgetPauses.number(YearMonth.from(budgetEnd(old, now).atZone(zone()))) + 1,
                until = BudgetPauses.number(YearMonth.from(now.atZone(zone()))),
            )
            // Ohne neue Lücke bleibt ein noch nicht geholter Wert leer.
            if (gaps != stored.orEmpty()) next = next + ("paused_periods" to F.s(gaps))
        }
        store.put(Table.BUDGETS, next)
    }

    /** Wann ein Budget endete; für früher ohne Datum beendete steht wie beim Abgleich die letzte Buchung, sonst die Anlagezeit. */
    private fun budgetEnd(budget: Row, now: Instant): Instant =
        F.instant(budget.str("archived_at")) ?: budgetArchiveStandIn(budget, store.all(Table.TRANSACTIONS), now)

    private fun isBudgetUsed(id: String): Boolean =
        listOf(Table.TRANSACTIONS, Table.FIXED_COSTS, Table.INSTALLMENT_PLANS, Table.SAVINGS_GOALS)
            .any { table -> store.all(table).any { it.str("budget_id") == id } }

    /**
     * Löscht ein Budget für die Person (iOS `remove`). Nur ein nie benutztes geht ganz; ein benutztes wird beendet und
     * verborgen, damit frühere Monate auf allen Geräten bleiben, wie sie waren.
     */
    fun deleteBudget(id: String, now: Instant = Instant.now()) = store.transaction {
        val budget = store.get(Table.BUDGETS, id) ?: return@transaction
        if (!isBudgetUsed(id)) {
            store.delete(Table.BUDGETS, id)
            return@transaction
        }
        archiveBudget(id, true, now)
        val ended = store.get(Table.BUDGETS, id) ?: budget
        // Ohne Datum hielte iOS die letzte Änderung für das Ende, also diesen Moment.
        val end = ended["archived_at"]?.takeIf { it != F.nul } ?: F.timestamp(budgetEnd(ended, now))
        store.put(Table.BUDGETS, ended + ("is_hidden" to F.b(true)) + ("archived_at" to end))
    }

    /** Räumt gelöschte Budgets weg, auf die nichts mehr zeigt; gibt ihre Zahl zurück. Gedacht für das Öffnen der Budgetseite. */
    fun purgeHidden(): Int = store.transaction {
        // Nur beendete: Eine frühere Android-Version konnte ein verborgenes Budget wieder aktiv machen.
        val unused = store.all(Table.BUDGETS).filter { it.bool("is_hidden") == true && it.bool("is_archived") == true && !isBudgetUsed(it.id()) }
        unused.forEach { store.delete(Table.BUDGETS, it.id()) }
        unused.size
    }

    /** Ein beendetes, nicht gelöschtes Budget des Bereichs mit diesem Namen, um es statt eines neuen anzubieten. */
    fun archivedBudget(name: String, household: String): Budget? {
        val wanted = name.trim().lowercase()
        if (wanted.isEmpty()) return null
        return store.all(Table.BUDGETS, household).map(Budget::of)
            .filter { it.isArchived && !it.isHidden && it.name.trim().lowercase() == wanted }
            .maxByOrNull { it.archivedAt ?: Instant.EPOCH }
    }

    // MARK: - Buchungen

    /**
     * Legt eine Buchung an oder ändert sie. In einen anderen Bereich zieht sie wie in iOS unter neuer ID um: Mit
     * der alten hielte der Abgleich sie im bisherigen Bereich für gelöscht und löschte sie auf dem Server ganz.
     * Wirft [AreaMoveError], ohne etwas zu ändern, wenn sie nicht umziehen kann.
     */
    fun saveTransaction(
        existing: Tx?,
        household: String,
        budgetId: String?,
        title: String,
        amount: BigDecimal,
        date: LocalDate,
        note: String,
        type: TransactionType,
        receiptPath: String? = existing?.receiptPath,
        id: String? = null,
    ) {
        val currentId = existing?.id ?: id
        val stored = currentId?.let { store.get(Table.TRANSACTIONS, it) }
        val oldHousehold = stored?.str("household_id") ?: existing?.householdId
        val moved = oldHousehold != null && !oldHousehold.equals(household, ignoreCase = true)
        // Vor jeder Änderung: In einen Bereich mit anderer Währung geht nichts.
        requireSameCurrency(oldHousehold, household)
        if (moved && stored != null && !canChangeArea(stored)) throw AreaMoveError(R.string.data_move_linked)
        val id = if (moved || currentId == null) newId() else currentId
        val receiptPath = if (moved) receiptPath?.let { moveReceipt(it, household, id) } else receiptPath
        // Nach einem Umzug ist es eine neue Buchung, ohne Marken und Aufrundung der alten.
        val old = stored.takeIf { !moved }
        // Die Uhrzeit einer bestehenden Buchung bleibt, wenn der Tag gleich ist.
        // Zieht die Buchung in einen anderen Bereich um und bleibt der Betrag der gerundete, gilt
        // wieder der echte Betrag (wie iOS `move`); der neue Bereich rundet nach seinen Regeln neu.
        val storedAmount = stored?.dec("round_up_original_amount")
            ?.takeIf { moved && stored.dec("amount")?.compareTo(amount.abs()) == 0 } ?: amount.abs()
        val bookedAt = if (existing != null && existing.date(zone()) == date) existing.bookedAt else bookingInstant(
            date,
            hasOccurrence = old?.str("fixed_cost_occurrence_date") != null || old?.str("savings_goal_occurrence_date") != null,
        )
        store.transaction {
        if (moved && stored != null) {
            stored.str("round_up_contribution_id")?.let { store.delete(Table.CONTRIBUTIONS, it.lowercase()) }
            store.delete(Table.TRANSACTIONS, stored.id())
        }
        val settled = settledPlan(old)
        val links = followLinks(old, amount.abs(), date, bookedAt, type)
        store.put(
            Table.TRANSACTIONS,
            row(
                Table.TRANSACTIONS,
                "id" to F.s(id),
                "household_id" to F.s(household),
                "budget_id" to F.s(budgetId?.takeIf { store.get(Table.BUDGETS, it)?.str("household_id") == household }),
                "title" to F.s(title.trim()),
                "amount" to F.n(storedAmount),
                "booked_at" to F.timestamp(bookedAt),
                "note" to F.s(note.trim()),
                "type" to F.s(type.raw),
                "fixed_cost_id" to F.s(links.str("fixed_cost_id")),
                "fixed_cost_occurrence_date" to F.s(links.str("fixed_cost_occurrence_date")),
                "fixed_cost_booking_automatic" to F.b(links.bool("fixed_cost_booking_automatic")),
                "savings_goal_id" to F.s(links.str("savings_goal_id")),
                "savings_goal_covered_amount" to (links["savings_goal_covered_amount"] ?: F.nul),
                "savings_goal_occurrence_date" to F.s(links.str("savings_goal_occurrence_date")),
                "savings_contribution_id" to F.s(links.str("savings_contribution_id")),
                "round_up_original_amount" to (old?.get("round_up_original_amount") ?: F.nul),
                "round_up_contribution_id" to F.s(old?.str("round_up_contribution_id")),
                "receipt_path" to F.s(receiptPath),
                "created_at" to (stored?.get("created_at")?.takeIf { it != F.nul } ?: F.timestamp(Instant.now())),
            ),
        )
        roundUpSavedTransaction(id, old?.dec("amount"), old?.dec("round_up_original_amount"), previousType = old?.str("type"))
        if (old != null) keepPastClosed(settled, old)
        }
    }

    /** Fixkosten und Sparziele bleiben in ihrem Bereich, ihre Buchungen also auch. */
    private fun canChangeArea(row: Row): Boolean =
        listOf("fixed_cost_id", "savings_goal_id", "savings_contribution_id").all { row.str(it) == null }

    /**
     * Der Pfad eines Belegs nennt Bereich und Buchung: Die Datei liegt danach auch unter dem neuen Pfad. Ist sie
     * nicht auf dem Gerät, zieht nichts um; der Abgleich löschte sie sonst mit der alten Buchung vom Server.
     */
    private fun moveReceipt(path: String, household: String, transaction: String): String {
        val data = receipts?.read(path) ?: throw AreaMoveError(R.string.data_move_receipt_missing)
        val target = ReceiptPath.make(household, transaction, ReceiptPath.filename(path) ?: "beleg.jpg")
        receipts.write(target, data)
        return target
    }

    /**
     * Was eine Änderung an Betrag, Datum oder Art mit den Verknüpfungen einer Buchung tut (iOS
     * `TransactionRepository.update`): Die Einzahlung folgt Betrag und Datum (bei Fixkosten-Deckung
     * höchstens der neue Betrag, und der Termin der Fixkosten bleibt). Ändert sich die Art, geht die Einzahlung samt den Marken des Sparziels;
     * ist es keine Ausgabe, werden auch die der Fixkosten gelöst. Ein Termin, den die Buchung nicht mehr belegt, wird bei
     * Automatik übersprungen, sonst bucht der Start ihn gleich wieder. Gibt die Verknüpfungsfelder zurück.
     */
    private fun followLinks(old: Row?, amount: BigDecimal, date: LocalDate, bookedAt: java.time.Instant, type: TransactionType): Row {
        val keys = listOf(
            "fixed_cost_id", "fixed_cost_occurrence_date", "fixed_cost_booking_automatic", "savings_goal_id",
            "savings_goal_covered_amount", "savings_goal_occurrence_date", "savings_contribution_id",
        )
        if (old == null) return emptyMap()
        var links: Row = keys.associateWith { old[it] ?: F.nul }
        val oldDate = old.str("booked_at")?.let { Tx.of(old).date(zone()) }
        val changed = (old.dec("amount") ?: BigDecimal.ZERO).compareTo(amount) != 0 || oldDate != date
        val contributionId = links.str("savings_contribution_id")?.lowercase()
        val contribution = contributionId?.let { store.get(Table.CONTRIBUTIONS, it) }
        // Eine Auszahlung ist als Rückerstattung gebucht: Nur eine geänderte Art löst, nicht die Art selbst.
        val typeChanged = TransactionType.from(old.str("type")) != type
        if (changed || typeChanged) contribution?.str("savings_goal_id")?.let(::skipPassedOccurrences)
        if (typeChanged && contributionId != null) {
            if (contribution != null) store.delete(Table.CONTRIBUTIONS, contributionId)
            links = links + ("savings_contribution_id" to F.nul) + ("savings_goal_id" to F.nul) + ("savings_goal_occurrence_date" to F.nul)
        } else if (changed && contribution != null) {
            val current = contribution.dec("amount") ?: BigDecimal.ZERO
            val sign = if (current.signum() < 0) BigDecimal.ONE.negate() else BigDecimal.ONE
            val linked = if (links.str("fixed_cost_id") == null) amount else current.abs().min(amount)
            store.put(
                Table.CONTRIBUTIONS,
                contribution + ("amount" to F.n(linked * sign)) + ("booked_at" to F.timestamp(bookedAt)) +
                    // Die Entnahme für Fixkosten behält ihren Termin, wie die Buchung.
                    (if (links.str("fixed_cost_id") == null && contribution.str("occurrence_date") != null) mapOf("occurrence_date" to F.day(date)) else emptyMap()),
            )
            if (links.str("fixed_cost_id") != null) {
                // Der Termin bleibt der gebuchte: Sonst wäre er wieder offen und würde ein zweites Mal gebucht.
                links = links + ("savings_goal_covered_amount" to (if (linked.signum() > 0) F.n(linked) else F.nul))
            } else if (links.str("savings_goal_occurrence_date") != null) {
                links = links + ("savings_goal_occurrence_date" to F.day(date))
            }
        }
        if (type != TransactionType.EXPENSE) {
            links = links + ("fixed_cost_id" to F.nul) + ("fixed_cost_occurrence_date" to F.nul) +
                ("fixed_cost_booking_automatic" to F.nul) + ("savings_goal_covered_amount" to F.nul)
        }
        // Ein Termin, den die Buchung jetzt nicht mehr belegt, darf nicht neu gebucht werden.
        val oldCost = old.str("fixed_cost_id")?.lowercase()
        val oldCostDay = F.date(old.str("fixed_cost_occurrence_date"))
        if (oldCost != null && oldCostDay != null &&
            !(links.str("fixed_cost_id")?.lowercase() == oldCost && F.date(links.str("fixed_cost_occurrence_date")) == oldCostDay)
        ) {
            val cost = costRow(oldCost)?.second
            if (cost != null && (old.bool("fixed_cost_booking_automatic") == true || cost.bool("automatic_booking") == true)) {
                skip(oldCost, oldCostDay)
            }
        }
        val oldGoal = old.str("savings_goal_id")?.lowercase()
        val oldGoalDay = F.date(old.str("savings_goal_occurrence_date"))
        if (oldGoal != null && oldGoalDay != null &&
            !(links.str("savings_goal_id")?.lowercase() == oldGoal && F.date(links.str("savings_goal_occurrence_date")) == oldGoalDay)
        ) {
            val goal = store.get(Table.SAVINGS_GOALS, oldGoal)
            if (goal != null) {
                store.put(Table.SAVINGS_GOALS, goal + ("skipped_occurrences" to F.s(Skipped.adding(goal.str("skipped_occurrences").orEmpty(), oldGoalDay))))
            }
        }
        return links
    }

    /**
     * Löscht eine Buchung samt verknüpfter Einzahlung; ein automatischer Termin wird nicht neu gebucht, ein manueller
     * wird wieder fällig. Gibt zurück, was [restoreTransaction] zum Zurückholen braucht; null, wenn es sie nicht gab.
     */
    fun deleteTransaction(id: String): DeletedTransaction? = store.transaction {
        val row = store.get(Table.TRANSACTIONS, id) ?: return@transaction null
        val settled = settledPlan(row)
        val planBefore = settled?.let { store.get(Table.INSTALLMENT_PLANS, it.id) }?.str("configuration_effective_date")
        val contributions = mutableListOf<Row>()
        var skippedDay: LocalDate? = null
        for (key in listOf("savings_contribution_id", "round_up_contribution_id")) {
            row.str(key)?.lowercase()?.let { contribution ->
                store.get(Table.CONTRIBUTIONS, contribution)?.let {
                    contributions += it
                    it.str("savings_goal_id")?.let(::skipPassedOccurrences)
                }
                store.delete(Table.CONTRIBUTIONS, contribution)
            }
        }
        row.str("fixed_cost_id")?.let { fixedCost ->
            val occurrence = F.date(row.str("fixed_cost_occurrence_date"))
            val cost = costRow(fixedCost.lowercase())?.second
            // Eine von Hand gebuchte Zahlung wird wieder fällig (so gewollt); nur bei Automatik
            // darf sie nicht beim nächsten Start neu entstehen.
            val stays = row.bool("fixed_cost_booking_automatic") == true || cost?.bool("automatic_booking") == true
            if (cost != null && occurrence != null && stays) {
                if (!Skipped.contains(cost.str("skipped_occurrences").orEmpty(), occurrence)) skippedDay = occurrence
                skip(fixedCost.lowercase(), occurrence)
            }
        }
        row.str("savings_goal_id")?.let { goalId ->
            val occurrence = F.date(row.str("savings_goal_occurrence_date"))
            val goal = store.get(Table.SAVINGS_GOALS, goalId.lowercase())
            if (goal != null && occurrence != null) {
                store.put(Table.SAVINGS_GOALS, goal + ("skipped_occurrences" to F.s(Skipped.adding(goal.str("skipped_occurrences").orEmpty(), occurrence))))
            }
        }
        store.delete(Table.TRANSACTIONS, id)
        keepPastClosed(settled, row)
        val planAfter = settled?.let { store.get(Table.INSTALLMENT_PLANS, it.id) }?.str("configuration_effective_date")
        DeletedTransaction(
            row, contributions, skippedDay,
            reopenedPlan = if (planBefore != planAfter) DeletedTransaction.ReopenedPlan(planBefore, planAfter) else null,
            receipt = row.str("receipt_path")?.let { receipts?.read(it) },
        )
    }

    /**
     * Holt eine gelöschte Buchung mit allem zurück, was daran hing (iOS `restore`). Gelöschte IDs bleiben im Abgleich
     * gelöscht, darum kommt sie unter einer neuen; nur eine von Hand gebuchte Fixkoste behält ihre, die aus dem Termin
     * folgt. Falsch, wenn es nichts zu tun gab: automatisch gebucht, schon zurückgeholt oder inzwischen neu gebucht.
     */
    fun restoreTransaction(deleted: DeletedTransaction): Boolean {
        if (!deleted.canBeUndone) return false
        val old = deleted.row
        val household = old.str("household_id").orEmpty()
        val keepsId = old.bool("fixed_cost_booking_automatic") == false
        val id = if (keepsId) old.id() else DeterministicId.restored(old.id())
        val oldPath = old.str("receipt_path")
        // Der Pfad nennt die Buchung; ohne die Datei gibt es unter der neuen ID nichts zu zeigen.
        val path = if (keepsId || oldPath == null) oldPath else
            deleted.receipt?.let { ReceiptPath.make(household, id, ReceiptPath.filename(oldPath) ?: "beleg.jpg") }
        val done = store.transaction {
            if (store.get(Table.HOUSEHOLDS, household) == null || isBookedAgain(old, id)) return@transaction false
            // Die Datei liegt schon da, wenn ein Abgleich die Zeile sieht.
            writeReceipt(path, deleted.receipt)
            var row = old + ("id" to F.s(id)) + ("receipt_path" to F.s(path)) +
                ("budget_id" to F.s(old.str("budget_id")?.takeIf { budgetBelongs(it, household) })) +
                ("savings_contribution_id" to F.nul) + ("round_up_contribution_id" to F.nul)
            for (contribution in deleted.contributions) {
                if (store.get(Table.SAVINGS_GOALS, contribution.str("savings_goal_id").orEmpty()) == null) continue
                val isRoundUp = contribution.id().equals(old.str("round_up_contribution_id"), ignoreCase = true)
                val contributionId = when {
                    keepsId -> contribution.id()
                    isRoundUp -> DeterministicId.roundUpContribution(id)
                    else -> newId()
                }
                store.put(
                    Table.CONTRIBUTIONS,
                    contribution + ("id" to F.s(contributionId)) +
                        ("transaction_id" to if (contribution.str("transaction_id") == null) F.nul else F.s(id)),
                )
                row = row + ((if (isRoundUp) "round_up_contribution_id" else "savings_contribution_id") to F.s(contributionId))
            }
            store.put(Table.TRANSACTIONS, row)
            undoSkips(deleted)
            true
        }
        // Das Aufräumen nach dem Löschen kann die Datei eben noch entfernt haben.
        if (done && path != null && receipts?.read(path) == null) writeReceipt(path, deleted.receipt)
        return done
    }

    private fun writeReceipt(path: String?, data: ByteArray?) {
        if (path != null && data != null) receipts?.write(path, data)
    }

    /** Schon zurückgeholt, oder der Termin ist von Hand oder von einem anderen Gerät neu gebucht. */
    private fun isBookedAgain(old: Row, restoredAs: String): Boolean {
        if (store.get(Table.TRANSACTIONS, restoredAs) != null) return true
        val cost = old.str("fixed_cost_id") ?: return false
        val day = F.date(old.str("fixed_cost_occurrence_date")) ?: return false
        return bookingsOf(cost).any { it.fixedCostOccurrence == day }
    }

    private fun undoSkips(deleted: DeletedTransaction) {
        val costId = deleted.row.str("fixed_cost_id")?.lowercase() ?: return
        deleted.skippedDay?.let { day ->
            costRow(costId)?.let { (table, row) ->
                store.put(table, row + ("skipped_occurrences" to F.s(Skipped.removing(row.str("skipped_occurrences").orEmpty(), day))))
            }
        }
        val plan = deleted.reopenedPlan ?: return
        val row = store.get(Table.INSTALLMENT_PLANS, costId) ?: return
        // Inzwischen von Hand geändert: Dann gilt das.
        if (row.str("configuration_effective_date") != plan.current) return
        store.put(Table.INSTALLMENT_PLANS, row + ("configuration_effective_date" to F.s(plan.previous)))
    }

    /** Die Ratenzahlung dieser Buchung, wenn sie abbezahlt ist. */
    private fun settledPlan(transaction: Row?): FixedCost? {
        val id = transaction?.str("fixed_cost_id")?.lowercase() ?: return null
        val plan = store.get(Table.INSTALLMENT_PLANS, id)?.let(FixedCost::of) ?: return null
        return plan.takeIf { InstallmentSchedule.of(it, bookingsOf(id))?.isPaidOff == true }
    }

    /**
     * Eine abbezahlte Ratenzahlung, die wieder offen ist, macht ab heute weiter. Sonst würden die Monate seit
     * der letzten Rate auf einmal nachgebucht. [old] ist die Buchung vor der Änderung.
     */
    private fun keepPastClosed(plan: FixedCost?, old: Row) {
        if (plan == null) return
        val row = store.get(Table.INSTALLMENT_PLANS, plan.id) ?: return
        // Eine frei gewordene Rate von Hand bleibt mit ihrem eigenen Termin fällig.
        val stillLinked = store.get(Table.TRANSACTIONS, old.id())?.str("fixed_cost_id") != null
        if (!plan.automatic && old.str("fixed_cost_occurrence_date") != null && !stillLinked) return
        if (InstallmentSchedule.of(FixedCost.of(row), bookingsOf(plan.id))?.isPaidOff != false) return
        val today = LocalDate.now(zone())
        val effective = maxOf(F.date(row.str("configuration_effective_date")) ?: today, today)
        store.put(Table.INSTALLMENT_PLANS, row + ("configuration_effective_date" to F.day(effective)))
    }

    private fun bookingsOf(costId: String): List<Tx> =
        store.all(Table.TRANSACTIONS).map(Tx::of).filter { it.fixedCostId.equals(costId, ignoreCase = true) }

    /**
     * Legt alle Buchungen eines Imports an, ganz oder gar nicht. Betrag immer positiv,
     * die Art bestimmt das Vorzeichen; ein Budget eines anderen Bereichs wird weggelassen.
     */
    fun importTransactions(drafts: List<ImportedTransaction>): Int = store.transaction {
        for (draft in drafts) {
            val id = newId()
            store.put(
                Table.TRANSACTIONS,
                row(
                    Table.TRANSACTIONS,
                    "id" to F.s(id),
                    "household_id" to F.s(draft.household),
                    "budget_id" to F.s(draft.budgetId?.takeIf { store.get(Table.BUDGETS, it)?.str("household_id") == draft.household }),
                    "title" to F.s(draft.title.trim()),
                    "amount" to F.n(draft.amount.abs()),
                    "booked_at" to F.timestamp(draft.bookedAt),
                    "note" to F.s(draft.note.trim()),
                    "type" to F.s(draft.type.raw),
                ),
            )
        }
        drafts.size
    }

    // MARK: - Fixkosten

    fun saveFixedCost(
        existing: FixedCost?,
        household: String,
        budgetId: String?,
        title: String,
        amount: BigDecimal,
        frequency: Frequency,
        schedule: Schedule,
        anchor: LocalDate,
        automatic: Boolean,
        note: String,
        reminder: Boolean? = null,
        paused: Boolean? = null,
        pauseUntil: LocalDate? = null,
        dayOfMonth: Int? = null,
        bookDue: Boolean = false,
        installment: Installment? = null,
    ) {
        val id = existing?.id ?: newId()
        // Eine Ratenzahlung rechnet in ganzen Cent wie der Server.
        val installment = installment?.let { Installment(it.total.cents(), it.paidBeforeAmount.cents(), it.paidBeforeCount) }
        val amount = if (existing?.isInstallment ?: (installment != null)) amount.cents() else amount
        // Aus einer Fixkoste wird keine Ratenzahlung und umgekehrt: Der Server führt beide getrennt.
        val isPlan = existing?.isInstallment ?: (installment != null)
        val table = if (isPlan) Table.INSTALLMENT_PLANS else Table.FIXED_COSTS
        val old = store.get(table, id)
        old?.str("household_id")?.let { requireSameCurrency(it, household) }
        val effective = effectiveDate(
            existing, household, budgetId, amount, frequency, schedule, anchor, automatic,
            reminder ?: old?.bool("reminder_enabled") ?: true,
            paused ?: old?.bool("is_paused") ?: false,
            if (paused != null) pauseUntil.takeIf { paused } else F.date(old?.str("pause_until")),
            installment,
        )
        val plan = if (!isPlan) emptyArray() else arrayOf(
            "total_amount" to F.n(installment?.total?.abs() ?: existing?.installmentTotal ?: BigDecimal.ZERO),
            "paid_before_amount" to F.n(installment?.paidBeforeAmount?.abs() ?: existing?.paidBeforeAmount ?: BigDecimal.ZERO),
            "paid_before_count" to F.i(maxOf(installment?.paidBeforeCount ?: existing?.paidBeforeCount ?: 0, 0)),
        )
        store.put(
            table,
            row(
                table,
                "id" to F.s(id),
                "household_id" to F.s(household),
                "budget_id" to F.s(budgetId),
                "title" to F.s(title.trim()),
                "amount" to F.n(amount),
                "frequency" to F.s(frequency.raw),
                "schedule" to F.s(schedule.raw),
                "anchor_date" to F.day(anchor),
                "configuration_effective_date" to F.day(effective),
                "day_of_month" to F.i(dayOfMonth ?: anchor.dayOfMonth),
                "automatic_booking" to F.b(automatic),
                "reminder_enabled" to F.b(reminder ?: old?.bool("reminder_enabled") ?: true),
                "is_paused" to F.b(paused ?: old?.bool("is_paused") ?: false),
                "pause_until" to if (paused != null) F.day(pauseUntil.takeIf { paused }) else F.s(old?.str("pause_until")),
                "note" to F.s(note.trim()),
                "skipped_occurrences" to F.s(old?.str("skipped_occurrences").orEmpty()),
                // Beim Anlegen gesetzt, danach nie überschrieben.
                "created_at" to (old?.get("created_at")?.takeIf { it != F.nul } ?: F.timestamp(Instant.now())),
                *plan,
            ),
        )
        // Wie in iOS aus dem Editor: Automatisch gebuchte Fixkosten buchen fällige Termine beim Speichern, nicht erst beim nächsten Start.
        if (bookDue && automatic) processAutomaticBookings()
    }

    /**
     * Ab wann die gespeicherte Fixkoste Termine hat (`configuration_effective_date`). Die Vorschau im Editor
     * fragt hier auch.
     */
    fun effectiveDate(
        existing: FixedCost?, household: String, budgetId: String?, amount: BigDecimal, frequency: Frequency,
        schedule: Schedule, anchor: LocalDate, automatic: Boolean, reminder: Boolean, paused: Boolean,
        pauseUntil: LocalDate?, installment: Installment?,
    ): LocalDate? {
        if (existing == null) return anchor
        val today = LocalDate.now(zone())
        // Eine Regeländerung (Rhythmus, Plan, Anker, Tag) gilt ab heute; Vergangenes bleibt unberührt.
        val ruleChanged = existing.frequency != frequency || existing.schedule != schedule ||
            existing.anchorDate != anchor || existing.dayOfMonth != anchor.dayOfMonth
        // Eine abbezahlte Ratenzahlung hat keine offenen Termine. Mehr zu zahlen darf die Monate dazwischen
        // nicht zurückbringen.
        val installmentChanged = installment != null && existing.isInstallment && (
            existing.installmentTotal!!.compareTo(installment.total.abs()) != 0 ||
                existing.paidBeforeAmount.compareTo(installment.paidBeforeAmount.abs()) != 0
            )
        // Auch Pause und Erinnerung gehören dazu (wie in der iOS-App): Wer die Pause beendet,
        // bucht die Zeit davor nicht nach, sondern macht ab heute weiter.
        val changed = installmentChanged || ruleChanged || existing.amount.compareTo(amount) != 0 ||
            existing.budgetId != budgetId || existing.automatic != automatic ||
            existing.reminderEnabled != reminder || existing.isPaused != paused ||
            existing.pauseUntil != pauseUntil || existing.householdId != household
        if (!changed) return existing.effectiveDate
        // Offene, vergangene Termine bleiben bei einer reinen Änderung fällig.
        // Der Wechsel von manuell auf automatisch bucht alte offene Termine nicht auf einmal nach (wie iOS).
        val switchedToAutomatic = !existing.automatic && automatic
        val firstOpenPast = if (ruleChanged || switchedToAutomatic) null else
            existing.nextOpenDue(bookingsOf(existing.id))?.takeIf { it < today }
        return maxOf(firstOpenPast ?: today, anchor)
    }

    /** Eine Sonderzahlung auf eine Ratenzahlung, höchstens in Höhe des Offenen. */
    fun addSpecialPayment(planId: String, amount: BigDecimal, date: LocalDate) = store.transaction {
        val amount = amount.cents()
        val plan = store.get(Table.INSTALLMENT_PLANS, planId)?.let(FixedCost::of)
        val open = plan?.let { InstallmentSchedule.of(it, bookingsOf(planId)) }?.open
        require(plan != null && open != null && amount.signum() > 0 && amount <= open) {
            Texts.s(R.string.data_special_payment_invalid)
        }
        val at = bookingInstant(date)
        store.put(
            Table.TRANSACTIONS,
            transactionRow(
                newId(), plan.householdId, activeBudget(plan.budgetId)?.takeIf { budgetBelongs(it, plan.householdId) },
                "${plan.title} (Sonderzahlung)", amount, at, "",
                // Ohne Termin: Sie ersetzt keine Rate.
                "fixed_cost_id" to F.s(plan.id),
                "fixed_cost_booking_automatic" to F.b(false),
                "created_at" to F.timestamp(Instant.now()),
            ),
        )
    }

    fun deleteFixedCost(id: String) = store.transaction {
        for (goal in store.all(Table.SAVINGS_GOALS)) {
            if (goal.str("fixed_cost_id") == id) store.put(Table.SAVINGS_GOALS, goal + ("fixed_cost_id" to F.nul))
        }
        costRow(id)?.let { (table, _) -> store.delete(table, id) }
    }

    // MARK: - Sparen

    private fun goalOf(row: Row): Goal =
        Goal.of(row, store.all(Table.CONTRIBUTIONS).map(Contribution::of).filter { it.goalId == row.id() })

    /** Hält die Termine fest, die der Plan ausgelassen hat, solange das Ziel voll war (iOS `skipPassedOccurrences`). */
    private fun skipPassedOccurrences(goalId: String) {
        val row = store.get(Table.SAVINGS_GOALS, goalId.lowercase()) ?: return
        val goal = goalOf(row)
        val skipped = SavingsPlan.skippedWithPassed(goal, LocalDate.now(zone()), zone())
        if (skipped != goal.skipped) store.put(Table.SAVINGS_GOALS, row + ("skipped_occurrences" to F.s(skipped)))
    }

    fun saveGoal(
        existing: Goal?,
        household: String,
        name: String,
        isReserve: Boolean,
        target: BigDecimal?,
        targetDate: LocalDate?,
        contribution: BigDecimal,
        icon: String,
        colorHex: String,
        automatic: Boolean,
        anchor: LocalDate,
        frequency: Frequency,
        schedule: Schedule,
        fixedCostId: String? = null,
        budgetId: String? = null,
        setBudget: Boolean = false,
        note: String? = null,
        setFixedCost: Boolean = false,
    ) {
        val id = existing?.id ?: newId()
        val old = store.get(Table.SAVINGS_GOALS, id)
        old?.str("household_id")?.let { requireSameCurrency(it, household) }
        // Wie iOS: Eine Fixkoste hat höchstens ein aktives Sparziel.
        if (existing == null && fixedCostId != null && store.all(Table.SAVINGS_GOALS).any {
                it.str("fixed_cost_id").equals(fixedCostId, ignoreCase = true) && it.bool("is_archived") != true
            }
        ) throw AreaMoveError(R.string.plan_goal_exists)
        // Beträge auf ganze Cent, kaufmännisch wie iOS (`NSDecimalRound(.plain)`).
        val target = target?.setScale(2, RoundingMode.HALF_UP)
        val contribution = contribution.setScale(2, RoundingMode.HALF_UP)
        val today = LocalDate.now(zone())
        // Ein höherer Zielbetrag holt die Termine nicht zurück, die ausfielen, solange das Ziel voll war.
        val raised = !isReserve && (target ?: BigDecimal.ZERO) > (old?.dec("target_amount") ?: BigDecimal.ZERO)
        val skipped = if (old != null && raised) SavingsPlan.skippedWithPassed(goalOf(old), today, zone())
        else old?.str("skipped_occurrences").orEmpty()
        // „Automatisch sparen“ einschalten spart ab jetzt, nicht für die Zeit davor.
        val switchedOn = existing != null && old != null && old.bool("automatic_booking") != true && automatic
        // Derselbe Start behält den Tag des Plans; er kann in einem kurzen Monat auf den Letzten fallen (Tag 31 am 28.
        // Februar). Das gilt auch für den Start, den der Editor beim Einschalten vorschlägt.
        val keepsDay = existing != null && (
            existing.anchorDate == anchor || switchedOn &&
                anchor == SavingsPlan.nextAnchor(existing.anchorDate, frequency, schedule, existing.dayOfMonth, today)
            )
        val dayOfMonth = if (existing != null && keepsDay) existing.dayOfMonth else anchor.dayOfMonth
        // Ändert sich der Rhythmus eines bestehenden Plans, läuft er ab dem nächsten
        // Termin weiter; Vergangenes wird nicht noch einmal gebucht.
        val rhythmChanged = existing != null && (
            existing.frequency != frequency || existing.schedule != schedule ||
                existing.dayOfMonth != dayOfMonth || existing.anchorDate != anchor
            )
        val effectiveAnchor = if (rhythmChanged || switchedOn) {
            SavingsPlan.nextAnchor(anchor, frequency, schedule, dayOfMonth, today)
        } else anchor
        store.put(
            Table.SAVINGS_GOALS,
            row(
                Table.SAVINGS_GOALS,
                "created_at" to creation(old),
                "id" to F.s(id),
                "household_id" to F.s(household),
                "budget_id" to F.s(if (setBudget) budgetId else old?.str("budget_id")),
                "fixed_cost_id" to F.s(if (setFixedCost) fixedCostId else (fixedCostId ?: old?.str("fixed_cost_id"))),
                "name" to F.s(name.trim()),
                "type" to F.s(if (isReserve) "reserve" else "goal"),
                "target_amount" to F.n(target),
                "target_date" to F.day(targetDate),
                "contribution_amount" to F.n(contribution),
                "frequency" to F.s(frequency.raw),
                "schedule" to F.s(schedule.raw),
                "anchor_date" to F.day(effectiveAnchor),
                "day_of_month" to F.i(dayOfMonth),
                "automatic_booking" to F.b(automatic),
                "note" to F.s(note?.trim() ?: old?.str("note").orEmpty()),
                "icon_name" to F.s(icon),
                "icon_color_hex" to F.s(colorHex),
                "sort_order" to F.i(old?.int("sort_order") ?: store.all(Table.SAVINGS_GOALS, household).size),
                "is_archived" to F.b(old?.bool("is_archived") ?: false),
                "skipped_occurrences" to F.s(skipped),
            ),
        )
        // Wie in iOS: ein automatischer Plan bucht fällige Termine beim Speichern, nicht erst beim nächsten Start.
        if (automatic) processAutomaticBookings()
    }

    fun archiveGoal(id: String, archived: Boolean) {
        val old = store.get(Table.SAVINGS_GOALS, id) ?: return
        var next = old + ("is_archived" to F.b(archived))
        // Beim Wiederherstellen nicht die Zeit der Pause nachbuchen: ab dem nächsten Termin weiter.
        val anchor = F.date(old.str("anchor_date"))
        if (!archived && old.bool("is_archived") == true && anchor != null) {
            val day = old.int("day_of_month") ?: anchor.dayOfMonth
            next = next + ("anchor_date" to F.day(
                SavingsPlan.nextAnchor(anchor, Frequency.from(old.str("frequency")), Schedule.from(old.str("schedule")), day, LocalDate.now(zone())),
            ))
        }
        store.put(Table.SAVINGS_GOALS, next)
    }

    fun deleteGoal(id: String) = store.transaction {
        val contributionIds = mutableSetOf<String>()
        for (row in store.all(Table.CONTRIBUTIONS)) {
            if (row.str("savings_goal_id") == id) {
                contributionIds += row.id().lowercase()
                store.delete(Table.CONTRIBUTIONS, row.id())
            }
        }
        // Die Buchungen bleiben im Verlauf, verlieren aber die Verknüpfung zum gelöschten Sparziel.
        for (tx in store.all(Table.TRANSACTIONS)) {
            val linked = tx.str("savings_goal_id")?.lowercase() == id.lowercase() ||
                tx.str("savings_contribution_id")?.lowercase() in contributionIds
            val rounded = tx.str("round_up_contribution_id")?.lowercase() in contributionIds
            if (!linked && !rounded) continue
            var updated = tx
            if (linked) {
                updated = updated + ("savings_goal_id" to F.nul) + ("savings_goal_occurrence_date" to F.nul) + ("savings_contribution_id" to F.nul)
            }
            if (rounded) {
                // Mit der Rücklage geht ihre Einzahlung: Der Kaufbetrag kommt zurück, damit Verlauf und Budget
                // keine Aufrundung ohne Rücklage enthalten (iOS `SavingsGoalDeletionService`).
                tx.dec("round_up_original_amount")?.let { updated = updated + ("amount" to F.n(it)) }
                updated = updated + ("round_up_original_amount" to F.nul) + ("round_up_contribution_id" to F.nul)
            }
            store.put(Table.TRANSACTIONS, updated)
        }
        store.delete(Table.SAVINGS_GOALS, id)
    }

    /**
     * Eine Ein- oder Auszahlung von Hand (Auszahlung negativ). Wie in der iOS-App entsteht dazu
     * eine verknüpfte Buchung: die Einzahlung als Ausgabe, die Auszahlung als Rückerstattung im
     * gewählten Budget (ohne Budget bleibt sie ohne Zuordnung).
     */
    fun addContribution(
        goal: Goal, amount: BigDecimal, date: LocalDate, note: String,
        budgetId: String? = null, booking: Boolean = true,
    ) = store.transaction {
        skipPassedOccurrences(goal.id)
        val at = bookingInstant(date)
        val id = newId()
        val bookingId = if (booking) newId() else null
        store.put(
            Table.CONTRIBUTIONS,
            row(
                Table.CONTRIBUTIONS,
                "id" to F.s(id),
                "household_id" to F.s(goal.householdId),
                "savings_goal_id" to F.s(goal.id),
                "amount" to F.n(amount),
                "booked_at" to F.timestamp(at),
                "note" to F.s(note.trim()),
                "automatic" to F.b(false),
                "occurrence_date" to F.nul,
                "transaction_id" to F.s(bookingId),
            ),
        )
        if (bookingId != null) {
            store.put(
                Table.TRANSACTIONS,
                transactionRow(
                    bookingId, goal.householdId, budgetId?.takeIf { budgetBelongs(it, goal.householdId) }, goal.name,
                    amount.abs(), at, note.trim().ifEmpty { goal.note },
                    "type" to F.s(if (amount.signum() >= 0) "expense" else "refund"),
                    "savings_goal_id" to F.s(goal.id),
                    "savings_contribution_id" to F.s(id),
                ),
            )
        }
    }

    /** Eine Auszahlung darf den Sparstand nicht unter null bringen. */
    fun withdrawalAllowed(goal: Goal, amount: BigDecimal): Boolean = goal.saved - amount.abs() >= BigDecimal.ZERO

    // MARK: - Automatische Buchungen

    /**
     * Bucht fällige Fixkosten und Sparpläne bis heute. Die IDs sind aus dem
     * Termin abgeleitet wie in der iOS-App, damit zwei Geräte dieselbe Buchung
     * bilden statt sie doppelt anzulegen.
     */
    /** Automatische Buchungen und Aufrunden; gibt die Zahl der Änderungen zurück. */
    fun runAutomations(): Int = processAutomaticBookings() + applyRoundUps()

    fun processAutomaticBookings(through: LocalDate = LocalDate.now(zone())): Int {
        var created = 0
        store.transaction {
            val costs = allCosts()
            val transactions = store.all(Table.TRANSACTIONS).map(Tx::of)
            val goals = store.all(Table.SAVINGS_GOALS)

            val goalMarkers = transactions.mapNotNull { t ->
                val goal = store.get(Table.TRANSACTIONS, t.id)?.str("savings_goal_id") ?: return@mapNotNull null
                val day = F.date(store.get(Table.TRANSACTIONS, t.id)?.str("savings_goal_occurrence_date")) ?: return@mapNotNull null
                DeterministicId.marker(goal, day)
            }.toMutableSet()
            for (goalRow in goals) {
                if (goalRow.bool("is_archived") == true || goalRow.bool("automatic_booking") != true) continue
                val rawAmount = goalRow.dec("contribution_amount") ?: BigDecimal.ZERO
                if (rawAmount.signum() <= 0) continue
                val household = goalRow.str("household_id").orEmpty()
                val budgetId = activeBudget(goalRow.str("budget_id"))
                if (!budgetBelongs(budgetId, household)) continue
                val anchor = F.date(goalRow.str("anchor_date")) ?: continue
                val skipped = goalRow.str("skipped_occurrences").orEmpty()
                val dates = Recurrence.dates(
                    anchor, Frequency.from(goalRow.str("frequency")), Schedule.from(goalRow.str("schedule")),
                    goalRow.int("day_of_month") ?: 1, anchor, through,
                )
                // Ein Sparziel hört beim Zielbetrag auf; der letzte Beitrag deckt nur den Rest.
                val goal = goalOf(goalRow)
                val resume = SavingsPlan.resumeDate(goal, through, zone())
                var remaining = SavingsPlan.remaining(goal.isReserve, goal.targetAmount, goal.saved)
                for (due in dates) {
                    val marker = DeterministicId.marker(goalRow.id(), due)
                    if (marker in goalMarkers || Skipped.contains(skipped, due) || resume != null && due < resume) continue
                    val contribution = DeterministicId.uuid("savings-contribution|$marker").toString().lowercase()
                    val booking = DeterministicId.uuid("savings-booking|$marker").toString().lowercase()
                    // Eine vorhandene Buchung wird nie neu geschrieben, auch wenn ihr Termin verschoben ankam (#537).
                    if (store.get(Table.TRANSACTIONS, booking) != null) continue
                    var amount = rawAmount
                    remaining?.let { left ->
                        if (left.signum() <= 0) break
                        amount = amount.min(left)
                        remaining = left - amount
                    }
                    val note = goalRow.str("note").orEmpty()
                    store.put(
                        Table.CONTRIBUTIONS,
                        row(
                            Table.CONTRIBUTIONS,
                            "id" to F.s(contribution), "household_id" to F.s(household),
                            "savings_goal_id" to F.s(goalRow.id()), "amount" to F.n(amount),
                            "booked_at" to F.timestamp(startOfDay(due)), "note" to F.s(note),
                            "automatic" to F.b(true), "occurrence_date" to F.day(due),
                            "transaction_id" to F.s(booking),
                        ),
                    )
                    store.put(
                        Table.TRANSACTIONS,
                        transactionRow(
                            booking, household, budgetId, goalRow.str("name").orEmpty(), amount, startOfDay(due), note,
                            "savings_goal_id" to F.s(goalRow.id()),
                            "savings_goal_occurrence_date" to F.day(due),
                            "savings_contribution_id" to F.s(contribution),
                        ),
                    )
                    goalMarkers += marker
                    created++
                }
            }
            // Wie in der iOS-App erst die Sparpläne, dann die Fixkosten: Deren Deckung sieht so
            // schon die neuen Einzahlungen.
            val existing = transactions.mapNotNull { t ->
                val cost = t.fixedCostId ?: return@mapNotNull null
                val day = t.fixedCostOccurrence ?: return@mapNotNull null
                DeterministicId.marker(cost, day)
            }.toMutableSet()
            for (cost in costs.filter { it.automatic }) {
                if (!budgetBelongs(activeBudget(cost.budgetId), cost.householdId)) continue
                for ((due, amount) in cost.plannedPayments(through, transactions)) {
                    val marker = DeterministicId.marker(cost.id, due)
                    if (marker in existing) continue
                    // Wie bei den Sparraten: Die Buchung dieses Termins gibt es schon (#537).
                    if (store.get(Table.TRANSACTIONS, fixedCostBookingId(marker)) != null) continue
                    bookFixedCost(cost, due, automatic = true, amount)
                    existing += marker
                    created++
                }
            }

        }
        return created
    }

    /** Bucht einen fälligen Termin einer Fixkoste von Hand. Gibt die ID der Buchung zurück, null, wenn es nichts zu buchen gab. */
    fun bookFixedCostNow(cost: FixedCost, due: LocalDate): String? = store.transaction {
        val marker = DeterministicId.marker(cost.id, due)
        val already = store.all(Table.TRANSACTIONS).map(Tx::of).any {
            it.fixedCostId != null && it.fixedCostOccurrence != null &&
                DeterministicId.marker(it.fixedCostId, it.fixedCostOccurrence) == marker
        }
        if (already) return@transaction null
        // Eine Ratenzahlung bucht, was an diesem Termin offen ist, und nichts mehr, wenn sie abbezahlt ist.
        val amount = if (!cost.isInstallment) cost.amount else
            InstallmentSchedule.of(cost, bookingsOf(cost.id))?.upcoming?.firstOrNull { it.date == due }?.amount
        amount?.let { bookFixedCost(cost, due, automatic = false, it) }
    }

    /** Bucht alle übergebenen fälligen Termine, ganz oder gar nicht („Alle fälligen buchen“). Gibt die IDs der neuen Buchungen zurück. */
    fun bookFixedCostsNow(items: List<Pair<FixedCost, LocalDate>>): List<String> = store.transaction {
        items.mapNotNull { (cost, due) -> bookFixedCostNow(cost, due) }
    }

    /**
     * Nimmt von Hand gebuchte Fixkosten zurück (iOS `undoBookings`): Buchung und Einzahlung gehen, der Termin ist wieder
     * fällig und gilt nicht als übersprungen. Automatische und unbekannte Buchungen bleiben. Gibt die Zahl zurück.
     */
    fun undoBookings(ids: List<String>): Int = store.transaction {
        val rows = ids.mapNotNull { store.get(Table.TRANSACTIONS, it) }
            .filter { it.bool("fixed_cost_booking_automatic") == false && it.str("fixed_cost_occurrence_date") != null }
        for (row in rows) {
            row.str("savings_contribution_id")?.let { store.delete(Table.CONTRIBUTIONS, it.lowercase()) }
            store.delete(Table.TRANSACTIONS, row.id())
        }
        rows.size
    }

    /** Einen Termin überspringen, ohne zu buchen. */
    fun skipFixedCost(cost: FixedCost, due: LocalDate) {
        skip(cost.id, due)
    }

    /** Auf ein beendetes Budget wird nichts mehr gebucht; die Buchung bleibt ohne Budget (iOS `Budget.ifActive`). */
    private fun activeBudget(id: String?): String? =
        id?.takeIf { store.get(Table.BUDGETS, it)?.bool("is_archived") != true }

    private fun budgetBelongs(budgetId: String?, household: String): Boolean =
        budgetId == null || store.get(Table.BUDGETS, budgetId)?.str("household_id") == household

    private fun transactionRow(
        id: String, household: String, budgetId: String?, title: String, amount: BigDecimal,
        at: Instant, note: String, vararg extra: Pair<String, JsonElement>,
    ): Row = row(
        Table.TRANSACTIONS,
        "id" to F.s(id), "household_id" to F.s(household), "budget_id" to F.s(budgetId),
        "title" to F.s(title), "amount" to F.n(amount), "booked_at" to F.timestamp(at),
        "note" to F.s(note), "type" to F.s("expense"),
        *extra,
    )

    private fun fixedCostBookingId(marker: String) = DeterministicId.uuid("fixedcost-booking|$marker").toString().lowercase()

    private fun bookFixedCost(cost: FixedCost, due: LocalDate, automatic: Boolean, amount: BigDecimal): String {
        val key = DeterministicId.marker(cost.id, due)
        // Frisch gelesen: Ein früherer Termin im selben Lauf hat den Sparstand schon verändert.
        val goals = store.all(Table.SAVINGS_GOALS)
        val contributions = store.all(Table.CONTRIBUTIONS).map(Contribution::of)
        // Ein verknüpftes Sparziel deckt einen Teil der Fixkosten.
        val linked = goals.firstOrNull {
            it.str("fixed_cost_id") == cost.id && it.bool("is_archived") != true && it.str("type") != "reserve"
        }
        val available = linked?.let { goal ->
            Goal.of(goal, contributions.filter { it.goalId == goal.id() }).coverable(due, zone())
        } ?: BigDecimal.ZERO
        val covered = available.min(amount)

        val bookingId = fixedCostBookingId(key)
        var redemptionId: String? = null
        if (linked != null && covered.signum() > 0) {
            // Nur beim Buchen von Hand, wie iOS: In einem Lauf der Automatik bucht die Sparrate
            // danach selbst, was bis heute fällig ist.
            if (!automatic) skipPassedOccurrences(linked.id())
            redemptionId = DeterministicId.uuid("fixedcost-redemption|$key").toString().lowercase()
            store.put(
                Table.CONTRIBUTIONS,
                row(
                    Table.CONTRIBUTIONS,
                    "id" to F.s(redemptionId), "household_id" to F.s(cost.householdId),
                    "savings_goal_id" to F.s(linked.id()), "amount" to F.n(covered.negate()),
                    "booked_at" to F.timestamp(startOfDay(due)),
                    "note" to F.s(Texts.s(R.string.data_fixed_cost_paid, cost.title)),
                    "automatic" to F.b(true), "occurrence_date" to F.day(due),
                    "transaction_id" to F.s(bookingId),
                ),
            )
        }
        store.put(
            Table.TRANSACTIONS,
            transactionRow(
                bookingId, cost.householdId, activeBudget(cost.budgetId), cost.title, amount, startOfDay(due), cost.note,
                "fixed_cost_id" to F.s(cost.id),
                "fixed_cost_occurrence_date" to F.day(due),
                "fixed_cost_booking_automatic" to F.b(automatic),
                "savings_goal_covered_amount" to (if (covered.signum() > 0) F.n(covered) else F.nul),
                "savings_contribution_id" to F.s(redemptionId),
            ),
        )
        return bookingId
    }

    /** Fixkosten, die für ihren Termin noch nicht gebucht sind und bis heute fällig waren. */
    fun pendingManualBookings(through: LocalDate = LocalDate.now(zone())): List<Pair<FixedCost, LocalDate>> {
        val booked = store.all(Table.TRANSACTIONS).map(Tx::of).mapNotNull {
            if (it.fixedCostId != null && it.fixedCostOccurrence != null) DeterministicId.marker(it.fixedCostId, it.fixedCostOccurrence) else null
        }.toSet()
        val transactions = store.all(Table.TRANSACTIONS).map(Tx::of)
        return allCosts().filter { !it.automatic }
            .flatMap { cost -> cost.plannedPayments(through, transactions).map { it.date }.filter { DeterministicId.marker(cost.id, it) !in booked }.map { cost to it } }
            .sortedBy { it.second }
    }

    // MARK: - Sonstiges

    /** Hat der Speicher nur den unberührten Standardbereich? */
    fun isPristine(): Boolean {
        val households = store.all(Table.HOUSEHOLDS)
        if (households.size != 1 || !Household.of(households[0]).isPersonal(households.map(Household::of))) return false
        return Table.entries.filter { it != Table.HOUSEHOLDS }.all { store.all(it).isEmpty() }
    }

    /** Noch nichts angelegt oder nur der unberührte Standardbereich. */
    fun isFresh(): Boolean = store.all(Table.HOUSEHOLDS).isEmpty() && Table.entries.all { store.all(it).isEmpty() } || isPristine()

    companion object {
        const val BRAND_HEX = "#1D5C43"
    }
}
