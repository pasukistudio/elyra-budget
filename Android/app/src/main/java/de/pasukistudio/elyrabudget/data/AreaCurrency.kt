package de.pasukistudio.elyrabudget.data

import androidx.annotation.StringRes
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import de.pasukistudio.elyrabudget.sync.AccountAreaStatus

/**
 * Welche Währungen die Person für einen Bereich wählen darf. Die Spalte, die Anzeige und die Übernahme sind
 * aktiv; eine andere Währung als Euro oder die eigene wartet auf diesen Schalter, bis die Version, die sie
 * versteht, weit verbreitet ist (Konzept „Mehrere Währungen“, 3.2). Wie `CurrencyFeature` in iOS.
 */
object CurrencyFeature {
    /** In der Version, die die Wahl öffnet, auf `true` setzen. */
    val foreignCurrenciesOpen = false

    /**
     * Nur für Debug-Builds: Öffnet die Wahl zum Testen. Die Activity setzt es aus dem Intent-Extra
     * `currencyChoiceOpen` (`adb shell am start ... --ez currencyChoiceOpen true`) oder aus dem Eintrag
     * `currency_choice_open` in den SharedPreferences `settings`.
     */
    @Volatile
    var debugOpen = false

    val isOpen: Boolean get() = foreignCurrenciesOpen || debugOpen

    /** Name des Intent-Extras und des Eintrags in den Einstellungen. */
    const val DEBUG_EXTRA = "currencyChoiceOpen"
    const val DEBUG_PREFERENCE = "currency_choice_open"

    /**
     * Die Auswahl für einen Bereich: alle, wenn der Schalter offen ist, sonst Euro, die eigene Währung der Person
     * und was der Bereich gerade hat.
     */
    fun choicesForArea(current: String, own: String, open: Boolean = isOpen): List<String> {
        if (open) return Currencies.known
        val now = Currencies.valid(current) ?: Currencies.DEFAULT
        val mine = Currencies.valid(own) ?: Currencies.DEFAULT
        return Currencies.known.filter { it == Currencies.DEFAULT || it == mine || it == now }
    }

    /**
     * Die Auswahl für die eigene Währung, die für neue Bereiche gilt: die vier früherer Versionen, bei offenem
     * Schalter alle, dazu die aktuelle.
     */
    fun choicesForOwn(current: String, open: Boolean = isOpen): List<String> {
        if (open) return Currencies.known
        val now = Currencies.valid(current) ?: Currencies.DEFAULT
        val earlier = listOf("EUR", "USD", "GBP", "CHF")
        return Currencies.known.filter { it in earlier || it == now }
    }
}

/**
 * Etwas kann nicht in den anderen Bereich umziehen. Ohne Angabe wegen der Währung: Buchungen, Fixkosten und
 * Sparziele behalten die ihres Bereichs.
 */
class AreaMoveError(@StringRes reason: Int = R.string.currency_move_different) : Exception(Texts.s(reason))

/** Die Währung eines Bereichs mit Inhalt lässt sich nicht mehr ändern. */
class AreaCurrencyLocked(val reason: CurrencyLock) : Exception(reason.text)

/** Warum sich die Währung eines Bereichs nicht ändern lässt. */
enum class CurrencyLock {
    /** Der Bereich hat schon Buchungen, Fixkosten oder Sparziele. */
    CONTENT,

    /** Nur wer den Bereich im Konto besitzt, darf die Währung ändern. */
    NOT_OWNER;

    val text: String
        get() = Texts.s(if (this == CONTENT) R.string.currency_locked_content else R.string.currency_locked_not_owner)
}

/** Die Währung der Zeile eines Bereichs; Euro, wenn sie keine hat. Null, wenn es den Bereich nicht gibt. */
fun RowStore.currencyOf(household: String): String? =
    get(Table.HOUSEHOLDS, household)?.let { it.str("currency")?.takeIf(String::isNotEmpty) ?: Currencies.DEFAULT }

/**
 * Ob im Bereich schon etwas mit einem Betrag liegt. Ab dann bleibt seine Währung: eine neue änderte nur das
 * Zeichen der Beträge. Gelöschte und archivierte Einträge zählen mit, wie in iOS.
 */
fun Repository.hasCurrencyContent(household: String): Boolean {
    fun nonZero(row: Row, column: String) = (row.dec(column) ?: java.math.BigDecimal.ZERO).signum() != 0
    return listOf(Table.TRANSACTIONS, Table.FIXED_COSTS, Table.INSTALLMENT_PLANS, Table.SAVINGS_GOALS)
        .any { store.all(it, household).isNotEmpty() } ||
        // Auch Budgetgrenzen, das Standardbudget und Monatsbudgets sind Beträge.
        store.all(Table.BUDGETS, household).any { nonZero(it, "spending_limit") } ||
        store.all(Table.ALLOCATIONS, household).any { nonZero(it, "amount") } ||
        store.get(Table.HOUSEHOLDS, household)?.let { nonZero(it, "standard_monthly_budget") } == true
}

/** Warum die Währung des Bereichs feststeht; null, wenn sie sich ändern lässt. */
fun Repository.currencyLock(household: Household, status: AccountAreaStatus = AccountAreaStatus.Unknown): CurrencyLock? = when {
    hasCurrencyContent(household.id) -> CurrencyLock.CONTENT
    // Wer nur Mitglied ist, darf sie nicht ändern; solange das Konto nicht geantwortet hat, gilt die Prüfung des Servers.
    status is AccountAreaStatus.Member -> CurrencyLock.NOT_OWNER
    else -> null
}

/** Darf die Währung dieses Bereichs geändert werden? `status` ist, was das Konto über die Person im Bereich sagt. */
fun Repository.canChangeCurrency(household: Household, status: AccountAreaStatus = AccountAreaStatus.Unknown): Boolean =
    currencyLock(household, status) == null

/**
 * Setzt die Währung eines Bereichs, wenn sie sich ändern lässt. Wirft [AreaCurrencyLocked], ohne etwas zu ändern;
 * ein Code, den die App nicht kennt, wird nicht gesetzt.
 */
fun Repository.setCurrency(household: String, code: String, status: AccountAreaStatus = AccountAreaStatus.Unknown) {
    val old = store.get(Table.HOUSEHOLDS, household) ?: return
    val valid = Currencies.valid(code) ?: return
    if (old.str("currency") == valid) return
    currencyLock(Household.of(old), status)?.let { throw AreaCurrencyLocked(it) }
    store.put(Table.HOUSEHOLDS, old + ("currency" to F.s(valid)))
}

/**
 * Ob etwas von einem Bereich in den anderen wandern darf. Fehlt auf einer Seite der Bereich, gibt es nichts zu
 * vergleichen.
 */
fun Repository.canMove(from: String?, to: String?): Boolean {
    if (from == null || to == null || from.equals(to, ignoreCase = true)) return true
    val old = store.currencyOf(from) ?: return true
    val new = store.currencyOf(to) ?: return true
    return old == new
}

/** Wirft [AreaMoveError], bevor etwas geändert wird. */
fun Repository.requireSameCurrency(from: String?, to: String?) {
    if (!canMove(from, to)) throw AreaMoveError()
}

/**
 * Vor dem Währungs-je-Bereich-Stand galt die eigene Einstellung der Person für alle Bereiche. Ab dem ersten Start
 * mit dieser Version zeigt jeder vorhandene Bereich genau diese Währung, damit sich nichts sichtbar ändert. Läuft
 * einmal. Ein leerer Speicher ist eine neue Installation, deren Bereiche mit der richtigen Währung entstehen.
 */
object AreaCurrencyMigration {
    /** Gibt zurück, ob Bereiche geändert wurden. `isDone` und `markDone` führen den Merker in den Einstellungen. */
    fun assignOwnCurrencyToAreas(store: RowStore, ownCurrency: String, isDone: () -> Boolean, markDone: () -> Unit): Boolean {
        if (isDone()) return false
        var changed = false
        run {
            store.transaction {
                for (area in store.all(Table.HOUSEHOLDS)) {
                    if (area.str("currency") == ownCurrency) continue
                    store.put(Table.HOUSEHOLDS, area + ("currency" to F.s(ownCurrency)))
                    changed = true
                }
            }
        }
        // Erst nach dem Speichern gemerkt: Schlägt es fehl, versucht der nächste Start es erneut.
        markDone()
        return changed
    }
}
