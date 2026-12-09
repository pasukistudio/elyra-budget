package de.pasukistudio.elyrabudget.data

import de.pasukistudio.elyrabudget.Texts
import java.text.DecimalFormatSymbols
import java.util.Locale

/**
 * Die Währung, in der die App gerade zeigt: die des gewählten Bereichs (wie `appCurrencyCode` in iOS). Ohne gewählten
 * Bereich die des ersten, dann die eigene der Person. Rein rechnend, auf der JVM prüfbar.
 */
object DisplayCurrency {
    fun of(areas: List<Household>, selected: String?, own: String): String {
        val area = areas.firstOrNull { it.id == selected }
            ?: areas.filter { !it.isArchived }.minByOrNull { it.sortOrder }
        return Currencies.valid(area?.currency) ?: Currencies.valid(own) ?: Currencies.DEFAULT
    }
}

/** Die Währungswahl im Bereichs-Editor (`BudgetGroupEditorView`): was gezeigt, angeboten und gespeichert wird. */
object AreaCurrencyForm {
    /** Die gezeigte Währung: die des Bereichs, bei einem neuen Bereich die eigene der Person. */
    fun chosen(code: String, own: String): String = code.ifEmpty { Currencies.valid(own) ?: Currencies.DEFAULT }

    /** Die Liste der Auswahl; ein Code, den diese Version nicht kennt, steht dabei, damit er sichtbar bleibt. */
    fun choices(chosen: String, own: String, open: Boolean = CurrencyFeature.isOpen): List<String> {
        val list = CurrencyFeature.choicesForArea(chosen, own, open)
        return if (Currencies.valid(chosen) == null) listOf(chosen) + list else list
    }

    /** Ein unbekannter Code bleibt, wie er ist: Die Auswahl ist dann gesperrt. */
    fun isKnown(chosen: String): Boolean = Currencies.valid(chosen) != null

    /**
     * Was beim Speichern übergeben wird: `null` lässt die Währung des Bereichs, wie sie ist (auch bei gesperrter
     * Währung oder wenn nichts geändert wurde); ein neuer Bereich bekommt die gezeigte.
     */
    fun saved(existing: Household?, picked: String, own: String, lock: CurrencyLock?): String? {
        if (lock != null) return null
        return if (existing == null) chosen(picked, own) else if (picked == existing.currency) null else picked
    }
}

/** Beträge im Eingabefeld: das Zeichen vorn oder hinten und der Platzhalter mit dem Trenner der Sprache. */
object AmountInputText {
    /** „0.00“ oder „0,00“, je nach Dezimaltrenner der App-Sprache. */
    fun placeholder(locale: Locale = Texts.locale): String =
        "0" + DecimalFormatSymbols.getInstance(locale).decimalSeparator + "00"

    fun symbol(code: String?, locale: Locale = Texts.locale): SymbolStyle =
        SymbolStyle(Currencies.valid(code) ?: Currencies.DEFAULT, locale)
}

/** Verschieben zwischen Bereichen in der Oberfläche: was die Auswahl sperrt. */
object AreaMoveChoices {
    /** Die Bereiche, in die etwas aus [origin] nicht verschoben werden darf (andere Währung). Ohne Ursprung: keine. */
    fun blocked(areas: List<Household>, origin: String?): Set<String> {
        val from = areas.firstOrNull { it.id.equals(origin, ignoreCase = true) } ?: return emptySet()
        return areas.filter { it.currency != from.currency }.map { it.id }.toSet()
    }
}
