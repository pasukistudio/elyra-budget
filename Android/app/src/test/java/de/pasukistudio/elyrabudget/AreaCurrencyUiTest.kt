package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.AmountInputText
import de.pasukistudio.elyrabudget.data.AreaCurrencyForm
import de.pasukistudio.elyrabudget.data.AreaMoveChoices
import de.pasukistudio.elyrabudget.data.AreaMoveError
import de.pasukistudio.elyrabudget.data.CurrencyFeature
import de.pasukistudio.elyrabudget.data.CurrencyLock
import de.pasukistudio.elyrabudget.data.Currencies
import de.pasukistudio.elyrabudget.data.DemoData
import de.pasukistudio.elyrabudget.data.DisplayCurrency
import de.pasukistudio.elyrabudget.data.Household
import de.pasukistudio.elyrabudget.data.Repository
import de.pasukistudio.elyrabudget.data.SymbolStyle
import de.pasukistudio.elyrabudget.data.TransactionType
import de.pasukistudio.elyrabudget.data.canMove
import de.pasukistudio.elyrabudget.data.currencyLock
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import java.math.BigDecimal
import java.time.LocalDate
import java.time.ZoneId
import java.util.Locale

/** Währung je Bereich, Stufe 2a: was die Oberfläche entscheidet, ohne Oberfläche geprüft. */
class AreaCurrencyUiTest {
    @After
    fun backToGerman() { TestTextSource.language = "de" }

    private fun english(block: () -> Unit) {
        TestTextSource.language = "en"
        try { block() } finally { TestTextSource.language = "de" }
    }

    private fun repo() = Repository(MemoryStore()) { ZoneId.of("Europe/Berlin") }

    private fun Repository.areas() = snapshot().households

    // MARK: - Anzeige je Bereich

    @Test
    fun theDisplayFollowsTheSelectedArea() {
        val repo = repo()
        val home = repo.saveHousehold(null, "Zuhause", "house", "#000000", BigDecimal.ZERO, currency = "EUR")
        val london = repo.saveHousehold(null, "London", "house", "#000000", BigDecimal.ZERO, currency = "GBP")
        val areas = repo.areas()
        assertEquals("GBP", DisplayCurrency.of(areas, london, "USD"))
        assertEquals("EUR", DisplayCurrency.of(areas, home, "USD"))
    }

    @Test
    fun withoutASelectionTheFirstAreaCountsThenTheOwnCurrency() {
        val repo = repo()
        val first = repo.saveHousehold(null, "Zuerst", "house", "#000000", BigDecimal.ZERO, currency = "CHF")
        repo.saveHousehold(null, "Danach", "house", "#000000", BigDecimal.ZERO, currency = "GBP")
        assertEquals("CHF", DisplayCurrency.of(repo.areas(), null, "USD"))
        assertEquals("CHF", DisplayCurrency.of(repo.areas(), "gibt-es-nicht", "USD"))
        // Ein archivierter erster Bereich zählt nicht.
        repo.archiveHousehold(first, true)
        assertEquals("GBP", DisplayCurrency.of(repo.areas(), null, "USD"))
        assertEquals("USD", DisplayCurrency.of(emptyList(), null, "USD"))
        assertEquals("EUR", DisplayCurrency.of(emptyList(), null, "JPY"))
    }

    @Test
    fun anUnknownCurrencyOfAnAreaFallsBackToTheOwn() {
        val area = Household.of(mapOf("id" to kotlinx.serialization.json.JsonPrimitive("x"), "currency" to kotlinx.serialization.json.JsonPrimitive("JPY")))
        assertEquals("GBP", DisplayCurrency.of(listOf(area), "x", "GBP"))
    }

    // MARK: - Währungswahl im Bereichs-Editor

    @Test
    fun aNewAreaStartsWithTheOwnCurrency() {
        assertEquals("GBP", AreaCurrencyForm.chosen("", "GBP"))
        assertEquals("EUR", AreaCurrencyForm.chosen("", "JPY"))
        assertEquals("USD", AreaCurrencyForm.chosen("USD", "GBP"))
        // Neu angelegt und nichts gewählt: die eigene wird gespeichert.
        assertEquals("GBP", AreaCurrencyForm.saved(null, "", "GBP", null))
        assertEquals("CHF", AreaCurrencyForm.saved(null, "CHF", "GBP", null))
    }

    @Test
    fun theListOfAnAreaHoldsEuroTheOwnAndTheCurrentUntilTheSwitchOpens() {
        assertEquals(listOf("EUR", "GBP"), AreaCurrencyForm.choices("EUR", "GBP", open = false))
        assertEquals(listOf("EUR", "USD", "GBP"), AreaCurrencyForm.choices("USD", "GBP", open = false))
        assertEquals(Currencies.known, AreaCurrencyForm.choices("EUR", "GBP", open = true))
        // Ein Code, den diese Version nicht kennt, steht zuoberst und bleibt sichtbar.
        assertEquals(listOf("JPY", "EUR"), AreaCurrencyForm.choices("JPY", "EUR", open = false))
        assertFalse(AreaCurrencyForm.isKnown("JPY"))
        assertTrue(AreaCurrencyForm.isKnown("PLN"))
        assertEquals(CurrencyFeature.choicesForArea("EUR", "GBP", open = false), AreaCurrencyForm.choices("EUR", "GBP", open = false))
    }

    @Test
    fun theListShowsTheNamesInTheLanguageOfTheApp() {
        assertEquals("Euro (€)", Currencies.title("EUR"))
        assertEquals("Britisches Pfund (£)", Currencies.title("GBP"))
        english {
            assertEquals("Euro (€)", Currencies.title("EUR"))
            assertEquals("British Pound (£)", Currencies.title("GBP"))
        }
        // Ein unbekannter Code steht, wie er ist.
        assertEquals("JPY", Currencies.title("JPY"))
    }

    @Test
    fun aLockedAreaSavesNoCurrencyAndShowsTheReason() {
        val repo = repo()
        val id = repo.saveHousehold(null, "Haushalt", "house", "#000000", BigDecimal.ZERO, currency = "USD")
        val open = repo.areas().first { it.id == id }
        assertNull(repo.currencyLock(open))
        // Geändert: die neue wird gespeichert; unverändert: nichts.
        assertEquals("GBP", AreaCurrencyForm.saved(open, "GBP", "EUR", null))
        assertNull(AreaCurrencyForm.saved(open, "USD", "EUR", null))

        repo.saveTransaction(null, id, null, "Brot", BigDecimal(2), LocalDate.of(2026, 12, 1), "", TransactionType.EXPENSE)
        val locked = repo.areas().first { it.id == id }
        val lock = repo.currencyLock(locked)
        assertEquals(CurrencyLock.CONTENT, lock)
        assertNull(AreaCurrencyForm.saved(locked, "GBP", "EUR", lock))
        assertTrue(lock!!.text.startsWith("Die Währung lässt sich nicht mehr ändern"))
        english {
            assertTrue(CurrencyLock.CONTENT.text.startsWith("The currency can no longer be changed"))
            assertEquals("Only the owner of the area can change the currency.", CurrencyLock.NOT_OWNER.text)
        }
        assertEquals("Nur die Besitzerin oder der Besitzer des Bereichs kann die Währung ändern.", CurrencyLock.NOT_OWNER.text)
    }

    // MARK: - Betragsfelder

    @Test
    fun thePlaceholderFollowsTheDecimalSeparatorOfTheLanguage() {
        assertEquals("0,00", AmountInputText.placeholder())
        english { assertEquals("0.00", AmountInputText.placeholder()) }
        assertEquals("0,00", AmountInputText.placeholder(Locale.forLanguageTag("fr-FR")))
        assertEquals("0.00", AmountInputText.placeholder(Locale.forLanguageTag("en-GB")))
        // Auch die Ressource des Editors stimmt mit dem Trenner der Sprache überein.
        assertEquals(Texts.s(R.string.editors_amount_placeholder), AmountInputText.placeholder())
    }

    @Test
    fun theSymbolStandsInFrontWhereTheLanguageWritesItThere() {
        val german = Locale.forLanguageTag("de-DE")
        val english = Locale.forLanguageTag("en-US")
        assertEquals(SymbolStyle("$", true), AmountInputText.symbol("USD", english))
        assertEquals(SymbolStyle("€", false), AmountInputText.symbol("EUR", german))
        assertEquals(SymbolStyle("£", true), AmountInputText.symbol("GBP", english))
        assertEquals(SymbolStyle("£", false), AmountInputText.symbol("GBP", german))
        // Ein unbekannter oder fehlender Code zeigt das Euro-Zeichen.
        assertEquals("€", AmountInputText.symbol(null, german).text)
        assertEquals("€", AmountInputText.symbol("JPY", german).text)
        // Und folgt der App-Sprache, wenn keine Sprache übergeben wird.
        assertFalse(AmountInputText.symbol("GBP").leads)
        english { assertTrue(AmountInputText.symbol("GBP").leads) }
    }

    @Test
    fun anAmountReadsTheSameAsItsFieldSymbolSide() {
        // Formatierter Betrag und Feld sind sich über die Seite einig: „£12.50“ gegen „12,50 £“.
        english {
            assertTrue(Currencies.format(BigDecimal("12.5"), "GBP").startsWith("£"))
            assertTrue(AmountInputText.symbol("GBP").leads)
        }
        assertTrue(Currencies.format(BigDecimal("12.5"), "GBP").trimEnd().endsWith("£"))
        assertFalse(AmountInputText.symbol("GBP").leads)
    }

    // MARK: - Verschieben

    @Test
    fun theAreaChoiceDimsAreasWithAnotherCurrency() {
        val repo = repo()
        val euro = repo.saveHousehold(null, "A", "house", "#000000", BigDecimal.ZERO, currency = "EUR")
        val euro2 = repo.saveHousehold(null, "B", "house", "#000000", BigDecimal.ZERO, currency = "EUR")
        val pound = repo.saveHousehold(null, "C", "house", "#000000", BigDecimal.ZERO, currency = "GBP")
        val franc = repo.saveHousehold(null, "D", "house", "#000000", BigDecimal.ZERO, currency = "CHF")
        val areas = repo.areas()
        assertEquals(setOf(pound, franc), AreaMoveChoices.blocked(areas, euro))
        assertEquals(setOf(euro, euro2, franc), AreaMoveChoices.blocked(areas, pound))
        // Eine neue Buchung hat keinen Ursprung: nichts ist gesperrt.
        assertEquals(emptySet<String>(), AreaMoveChoices.blocked(areas, null))
        // Die Oberfläche und die Logik sind sich einig.
        for (from in areas) for (to in areas) {
            assertEquals("${from.name} nach ${to.name}", repo.canMove(from.id, to.id), to.id !in AreaMoveChoices.blocked(areas, from.id))
        }
    }

    @Test
    fun aRefusedMoveBecomesATextInsteadOfACrash() {
        val repo = repo()
        val euro = repo.saveHousehold(null, "Haushalt", "house", "#000000", BigDecimal.ZERO, currency = "EUR")
        val pound = repo.saveHousehold(null, "Urlaub", "house", "#000000", BigDecimal.ZERO, currency = "GBP")
        repo.saveTransaction(null, euro, null, "Einkauf", BigDecimal(20), LocalDate.of(2026, 12, 1), "", TransactionType.EXPENSE)
        val booking = repo.snapshot().transactions.single()
        val error = assertThrows(AreaMoveError::class.java) {
            repo.saveTransaction(booking, pound, null, "Einkauf", BigDecimal(20), LocalDate.of(2026, 12, 1), "", TransactionType.EXPENSE)
        }
        assertTrue(error.message!!.startsWith("Der andere Bereich hat eine andere Währung."))
        english { assertTrue(AreaMoveError().message!!.startsWith("The other area uses a different currency.")) }
        assertEquals(euro, repo.snapshot().transactions.single().householdId)
        // Auch die Fußnote der gesperrten Auswahl gibt es in beiden Sprachen.
        assertEquals("Bereiche mit einer anderen Währung stehen nicht zur Auswahl. Beträge werden nie umgerechnet.", Texts.s(R.string.currencyui_blocked_areas))
        english { assertEquals("Areas with a different currency can’t be selected. Amounts are never converted.", Texts.s(R.string.currencyui_blocked_areas)) }
    }

    // MARK: - Einstellungen

    @Test
    fun theTextsOfTheSettingsSayThatExistingAreasStay() {
        assertEquals("Standardwährung für neue Bereiche", Texts.s(R.string.currencyui_default_for_new))
        assertTrue(Texts.s(R.string.currencyui_default_footer).contains("bestehende Beträge ändern sich nicht"))
        english {
            assertEquals("Default Currency for New Areas", Texts.s(R.string.currencyui_default_for_new))
            assertTrue(Texts.s(R.string.currencyui_default_footer).contains("existing amounts don’t change"))
        }
        // Die eigene Auswahl bleibt ohne offenen Schalter bei den vier früheren Währungen und der aktuellen.
        assertEquals(listOf("EUR", "USD", "GBP", "CHF"), CurrencyFeature.choicesForOwn("EUR", open = false))
        assertEquals(listOf("EUR", "USD", "GBP", "CHF", "PLN"), CurrencyFeature.choicesForOwn("PLN", open = false))
    }

    // MARK: - Demodaten

    private fun seeded(pound: Boolean): Repository {
        val repo = repo()
        DemoData.populate(repo, wholeMonth = true, pound = pound)
        return repo
    }

    @Test
    fun theDemoDataHasNoPoundAreaUnlessAsked() {
        val repo = seeded(pound = false)
        assertTrue(repo.areas().none { it.name == DemoData.POUND_AREA })
        assertTrue(repo.areas().all { it.currency == "EUR" })
    }

    private fun checkPoundArea(repo: Repository, hotel: String, food: String, oyster: String) {
        val snapshot = repo.snapshot()
        val london = snapshot.households.single { it.name == DemoData.POUND_AREA }
        assertEquals("GBP", london.currency)
        assertEquals(0, BigDecimal(900).compareTo(london.standardMonthlyBudget))
        assertEquals(2, snapshot.households.size)
        assertEquals("EUR", snapshot.households.first { it.id != london.id }.currency)

        val budgets = snapshot.budgets.filter { it.householdId == london.id }
        assertEquals(listOf(hotel, food), budgets.map { it.name })
        assertEquals(listOf(600, 300), budgets.map { it.limit.toInt() })

        val bookings = snapshot.transactions.filter { it.householdId == london.id }
        assertEquals(3, bookings.size)
        assertEquals(0, BigDecimal("445.70").compareTo(bookings.fold(BigDecimal.ZERO) { sum, t -> sum + t.amount }))
        assertEquals(hotel, bookings.first { it.amount == BigDecimal("412.50") }.title)
        assertTrue(bookings.all { it.budgetId in budgets.map { b -> b.id } })

        val fixed = snapshot.fixedCosts.filter { it.householdId == london.id }
        assertEquals(listOf(oyster), fixed.map { it.title })
        assertEquals(0, BigDecimal("35.00").compareTo(fixed.single().amount))

        // Der Bereich in Pfund hat Inhalt, seine Währung steht fest.
        assertEquals(CurrencyLock.CONTENT, repo.currencyLock(london))
    }

    @Test
    fun theDemoDataHasAPoundAreaInGerman() {
        checkPoundArea(seeded(pound = true), "Hotel", "Essen", "Oyster Card")
    }

    @Test
    fun theDemoDataHasAPoundAreaInEnglish() {
        english { checkPoundArea(seeded(pound = true), "Hotel", "Food", "Oyster Card") }
    }

    @Test
    fun thePoundAreaStaysAfterTheHomeAreaAndIsShownInPounds() {
        val repo = seeded(pound = true)
        val areas = repo.areas().sortedBy { it.sortOrder }
        assertEquals(DemoData.POUND_AREA, areas.last().name)
        assertEquals("GBP", DisplayCurrency.of(repo.areas(), areas.last().id, "EUR"))
        assertEquals("EUR", DisplayCurrency.of(repo.areas(), areas.first().id, "GBP"))
        english { assertEquals("£412.50", Currencies.format(BigDecimal("412.50"), "GBP")) }
    }
}
