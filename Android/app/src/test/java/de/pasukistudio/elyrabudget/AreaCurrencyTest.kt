package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.AreaCurrencyLocked
import de.pasukistudio.elyrabudget.data.AreaCurrencyMigration
import de.pasukistudio.elyrabudget.data.AreaMoveError
import de.pasukistudio.elyrabudget.data.BackupCodec
import de.pasukistudio.elyrabudget.data.BackupProfile
import de.pasukistudio.elyrabudget.data.CurrencyFeature
import de.pasukistudio.elyrabudget.data.CurrencyLock
import de.pasukistudio.elyrabudget.data.Currencies
import de.pasukistudio.elyrabudget.data.F
import de.pasukistudio.elyrabudget.data.Frequency
import de.pasukistudio.elyrabudget.data.Household
import de.pasukistudio.elyrabudget.data.Repository
import de.pasukistudio.elyrabudget.data.Schedule
import de.pasukistudio.elyrabudget.data.SymbolStyle
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.TransactionType
import de.pasukistudio.elyrabudget.data.canChangeCurrency
import de.pasukistudio.elyrabudget.data.canMove
import de.pasukistudio.elyrabudget.data.currencyLock
import de.pasukistudio.elyrabudget.data.id
import de.pasukistudio.elyrabudget.data.setCurrency
import de.pasukistudio.elyrabudget.data.str
import de.pasukistudio.elyrabudget.sync.AccountAreaStatus
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.JsonPrimitive
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import java.math.BigDecimal
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.util.Locale

/** Währung je Bereich, Stufe 1: Tabelle, Anzeige, Übernahme, Auswahl, Sperren, Abgleich und Sicherung (wie die iOS-Tests `Waehrung`). */
class AreaCurrencyTest {
    @After
    fun backToGerman() { TestTextSource.language = "de" }

    private fun norm(text: String) = text.replace(' ', ' ').replace(' ', ' ')

    private fun english(block: () -> Unit) {
        TestTextSource.language = "en"
        try { block() } finally { TestTextSource.language = "de" }
    }

    // MARK: - Tabelle

    @Test
    fun theTableHasTheTwelveCodesInPickerOrder() {
        assertEquals(listOf("EUR", "USD", "GBP", "CHF", "CAD", "AUD", "NZD", "SEK", "NOK", "DKK", "PLN", "CZK"), Currencies.known)
        assertTrue(Currencies.known.all { Currencies.fractionDigits(it) == 2 })
        assertTrue(Currencies.known.map { Currencies.symbol(it) }.toSet().containsAll(listOf("€", "$", "£", "CHF", "zł", "Kč")))
        assertEquals("€", Currencies.symbol("XYZ"))
        assertNull(Currencies.valid("JPY"))
        assertEquals("GBP", Currencies.valid("GBP"))
    }

    @Test
    fun theRegionDecidesTheDefaultCurrencyOfANewInstallation() {
        assertEquals("GBP", Currencies.regionDefault(Locale("en", "GB")))
        assertEquals("CHF", Currencies.regionDefault(Locale("de", "CH")))
        assertEquals("AUD", Currencies.regionDefault(Locale("en", "AU")))
        assertEquals("PLN", Currencies.regionDefault(Locale("pl", "PL")))
        // Nicht in der Liste oder ohne Land: Euro.
        assertEquals("EUR", Currencies.regionDefault(Locale("ja", "JP")))
        assertEquals("EUR", Currencies.regionDefault(Locale("de", "DE")))
        assertEquals("EUR", Currencies.regionDefault(Locale("en")))
    }

    @Test
    fun titlesUseTheNameInTheLanguageOfTheApp() {
        assertEquals("Euro (€)", Currencies.title("EUR"))
        assertEquals("Britisches Pfund (£)", Currencies.title("GBP"))
        english {
            assertEquals("Euro (€)", Currencies.title("EUR"))
            assertEquals("British Pound (£)", Currencies.title("GBP"))
        }
        assertEquals("JPY", Currencies.title("JPY"))
    }

    @Test
    fun amountsTakeSymbolAndPlaceFromTheLanguage() {
        val amount = BigDecimal("1234.5")
        assertEquals("1.234,50 €", norm(Currencies.format(amount, "EUR")))
        assertEquals("1.234,50 £", norm(Currencies.format(amount, "GBP")))
        assertEquals("1.234,50 CHF", norm(Currencies.format(amount, "CHF")))
        english {
            assertEquals("€1,234.50", norm(Currencies.format(amount, "EUR")))
            assertEquals("£1,234.50", norm(Currencies.format(amount, "GBP")))
            for (code in Currencies.known) assertTrue(code, norm(Currencies.format(amount, code)).contains("1,234.50"))
        }
        assertTrue(norm(Currencies.format(amount, "PLN")).startsWith("1.234,50"))
    }

    @Test
    fun theSymbolStyleKnowsTheSideOfTheSymbol() {
        val german = Locale.forLanguageTag("de-DE")
        val english = Locale.forLanguageTag("en-US")
        assertEquals(SymbolStyle("€", false), SymbolStyle("EUR", german))
        assertEquals(SymbolStyle("€", true), SymbolStyle("EUR", english))
        assertEquals(SymbolStyle("£", true), SymbolStyle("GBP", english))
        assertEquals(SymbolStyle("£", false), SymbolStyle("GBP", german))
        assertEquals(SymbolStyle("CHF", false), SymbolStyle("CHF", german))
        assertTrue(SymbolStyle("USD", english).leads)
        assertFalse(SymbolStyle("USD", german).leads)
        // Ein unbekannter Code bleibt lesbar.
        assertFalse(SymbolStyle("XXX", german).text.isEmpty())
    }

    // MARK: - Schalter

    @Test
    fun theChoiceOfAForeignCurrencyWaitsForTheSwitch() {
        assertEquals(listOf("EUR"), CurrencyFeature.choicesForArea("EUR", "EUR", open = false))
        assertEquals(listOf("EUR", "GBP"), CurrencyFeature.choicesForArea("EUR", "GBP", open = false))
        assertEquals(listOf("EUR", "CAD"), CurrencyFeature.choicesForArea("CAD", "EUR", open = false))
        assertEquals(Currencies.known, CurrencyFeature.choicesForArea("EUR", "EUR", open = true))
        assertEquals(listOf("EUR", "USD", "GBP", "CHF"), CurrencyFeature.choicesForOwn("EUR", open = false))
        assertEquals(listOf("EUR", "USD", "GBP", "CHF", "AUD"), CurrencyFeature.choicesForOwn("AUD", open = false))
        assertEquals(Currencies.known, CurrencyFeature.choicesForOwn("EUR", open = true))
        // Ausgeliefert geschlossen; nur ein Debug-Build darf es zum Testen öffnen.
        assertFalse(CurrencyFeature.foreignCurrenciesOpen)
        assertFalse(CurrencyFeature.isOpen)
        CurrencyFeature.debugOpen = true
        try { assertEquals(Currencies.known, CurrencyFeature.choicesForOwn("EUR")) } finally { CurrencyFeature.debugOpen = false }
    }

    // MARK: - Übernahme

    private class Flag { var done = false }

    private fun migrate(store: MemoryStore, own: String, flag: Flag) =
        AreaCurrencyMigration.assignOwnCurrencyToAreas(store, own, { flag.done }, { flag.done = true })

    @Test
    fun existingAreasKeepTheCurrencyThePersonHadChosen() {
        val store = MemoryStore()
        val repo = Repository(store)
        val home = repo.saveHousehold(null, "Haushalt", "house", "#000000", BigDecimal.ZERO)
        val travel = repo.saveHousehold(null, "Reise", "house", "#000000", BigDecimal.ZERO)
        // So liegen Bereiche früherer Versionen im Speicher: ohne Währung.
        for (id in listOf(home, travel)) store.put(Table.HOUSEHOLDS, store.get(Table.HOUSEHOLDS, id)!! - "currency")
        val flag = Flag()

        assertTrue(migrate(store, "USD", flag))
        assertEquals("USD", repo.snapshot().households.first { it.id == home }.currency)
        assertEquals("USD", repo.snapshot().households.first { it.id == travel }.currency)

        // Einmalig: Eine spätere Wahl des Bereichs bleibt.
        repo.setCurrency(home, "GBP")
        assertFalse(migrate(store, "USD", flag))
        assertEquals("GBP", repo.snapshot().households.first { it.id == home }.currency)
    }

    @Test
    fun aNewInstallationHasNothingToCarryOver() {
        val store = MemoryStore()
        val flag = Flag()
        // Leerer Speicher: nichts zu ändern, der Merker ist trotzdem gesetzt.
        assertFalse(migrate(store, "USD", flag))
        assertTrue(flag.done)
        // Ein Bereich danach, mit anderer Währung, wird nicht umgeschrieben.
        val repo = Repository(store, newAreaCurrency = { "GBP" })
        repo.ensureDefaultHousehold()
        assertFalse(migrate(store, "USD", flag))
        assertEquals("GBP", repo.snapshot().households.single().currency)
    }

    @Test
    fun newAreasTakeTheOwnCurrencyAndAFirstAreaTheRegion() {
        val own = arrayOf("CHF")
        val store = MemoryStore()
        val repo = Repository(store, newAreaCurrency = { own[0] })
        repo.ensureDefaultHousehold()
        assertEquals("CHF", repo.snapshot().households.single().currency)
        val id = repo.saveHousehold(null, "Neu", "house", "#000000", BigDecimal.ZERO)
        assertEquals("CHF", repo.snapshot().households.first { it.id == id }.currency)

        // Ohne Angabe bleibt die Währung des Bereichs, mit Angabe wird sie gesetzt.
        own[0] = "USD"
        val existing = repo.snapshot().households.first { it.id == id }
        repo.saveHousehold(existing, "Neu", "house", "#000000", BigDecimal.ZERO)
        assertEquals("CHF", repo.snapshot().households.first { it.id == id }.currency)
        repo.saveHousehold(existing, "Neu", "house", "#000000", BigDecimal.ZERO, currency = "GBP")
        assertEquals("GBP", repo.snapshot().households.first { it.id == id }.currency)
        // Ein unbekannter Code wird nicht gesetzt.
        repo.saveHousehold(repo.snapshot().households.first { it.id == id }, "Neu", "house", "#000000", BigDecimal.ZERO, currency = "JPY")
        assertEquals("GBP", repo.snapshot().households.first { it.id == id }.currency)
        // Zeilen ohne Spalte gelten als Euro.
        assertEquals("EUR", Household.of(mapOf("id" to JsonPrimitive("x"))).currency)
    }

    @Test
    fun theSystemRegionDoesNotLeakIntoTests() {
        // Der Standard des Speichers ist Euro, egal in welcher Region die Tests laufen.
        val repo = Repository(MemoryStore())
        repo.ensureDefaultHousehold()
        assertEquals("EUR", repo.snapshot().households.single().currency)
    }

    // MARK: - Sperren

    private fun Repository.area(id: String) = snapshot().households.first { it.id == id }

    @Test
    fun anAreaWithContentKeepsItsCurrency() {
        val repo = Repository(MemoryStore()) { ZoneId.of("Europe/Berlin") }
        val area = repo.saveHousehold(null, "Haushalt", "house", "#000000", BigDecimal.ZERO)
        assertTrue(repo.canChangeCurrency(repo.area(area)))
        repo.setCurrency(area, "USD")
        assertEquals("USD", repo.area(area).currency)

        repo.saveTransaction(null, area, null, "Brot", BigDecimal(2), LocalDate.of(2026, 12, 1), "", TransactionType.EXPENSE)
        assertFalse(repo.canChangeCurrency(repo.area(area)))
        assertEquals(CurrencyLock.CONTENT, repo.currencyLock(repo.area(area)))
        assertThrows(AreaCurrencyLocked::class.java) { repo.setCurrency(area, "GBP") }
        assertThrows(AreaCurrencyLocked::class.java) {
            repo.saveHousehold(repo.area(area), "Haushalt", "house", "#000000", BigDecimal.ZERO, currency = "GBP")
        }
        assertEquals("USD", repo.area(area).currency)
        // Dieselbe Währung zu speichern ist kein Wechsel.
        repo.saveHousehold(repo.area(area), "Haushalt", "house", "#000000", BigDecimal.ONE, currency = "USD")

        val other = repo.saveHousehold(null, "Leer", "house", "#000000", BigDecimal.ZERO)
        repo.saveFixedCost(null, other, null, "Miete", BigDecimal(500), Frequency.MONTHLY, Schedule.FIXED_DAY, LocalDate.of(2026, 1, 1), false, "")
        assertFalse(repo.canChangeCurrency(repo.area(other)))

        val third = repo.saveHousehold(null, "Ziel", "house", "#000000", BigDecimal.ZERO)
        repo.saveGoal(null, third, "Reise", false, BigDecimal(100), null, BigDecimal(10), "star", "#007AFF", false, LocalDate.of(2026, 12, 1), Frequency.MONTHLY, Schedule.FIXED_DAY)
        assertFalse(repo.canChangeCurrency(repo.area(third)))
    }

    @Test
    fun deletedAndArchivedEntriesStillLockTheCurrency() {
        val store = MemoryStore()
        val repo = Repository(store) { ZoneId.of("Europe/Berlin") }
        val area = repo.saveHousehold(null, "Haushalt", "house", "#000000", BigDecimal.ZERO)
        repo.saveGoal(null, area, "Reise", false, BigDecimal(100), null, BigDecimal(10), "star", "#007AFF", false, LocalDate.of(2026, 12, 1), Frequency.MONTHLY, Schedule.FIXED_DAY)
        val goal = store.all(Table.SAVINGS_GOALS).single()
        // Archiviert und als gelöscht markiert (wie ein Eintrag vom Server): die Zeile liegt noch im Speicher.
        store.put(Table.SAVINGS_GOALS, goal + ("is_archived" to F.b(true)) + ("deleted_at" to F.s("2026-12-02T10:00:00Z")))
        assertFalse(repo.canChangeCurrency(repo.area(area)))
    }

    @Test
    fun aMemberMayNotChangeTheCurrency() {
        val repo = Repository(MemoryStore())
        val area = repo.saveHousehold(null, "Haushalt", "house", "#000000", BigDecimal.ZERO)
        assertTrue(repo.canChangeCurrency(repo.area(area), AccountAreaStatus.Owner(1)))
        assertTrue(repo.canChangeCurrency(repo.area(area), AccountAreaStatus.Checking))
        assertTrue(repo.canChangeCurrency(repo.area(area), AccountAreaStatus.SignedOut))
        assertFalse(repo.canChangeCurrency(repo.area(area), AccountAreaStatus.Member))
        assertEquals(CurrencyLock.NOT_OWNER, repo.currencyLock(repo.area(area), AccountAreaStatus.Member))
        assertThrows(AreaCurrencyLocked::class.java) { repo.setCurrency(area, "GBP", AccountAreaStatus.Member) }
        assertEquals("EUR", repo.area(area).currency)
        assertEquals("Only the owner of the area can change the currency.", run {
            var text = ""
            english { text = CurrencyLock.NOT_OWNER.text }
            text
        })
    }

    // MARK: - Verschieben

    @Test
    fun somethingMovesOnlyBetweenAreasWithTheSameCurrency() {
        val repo = Repository(MemoryStore())
        val euro = repo.saveHousehold(null, "A", "house", "#000000", BigDecimal.ZERO, currency = "EUR")
        val otherEuro = repo.saveHousehold(null, "B", "house", "#000000", BigDecimal.ZERO, currency = "EUR")
        val pound = repo.saveHousehold(null, "C", "house", "#000000", BigDecimal.ZERO, currency = "GBP")
        assertTrue(repo.canMove(euro, otherEuro))
        assertFalse(repo.canMove(euro, pound))
        assertTrue(repo.canMove(euro, euro))
        assertTrue(repo.canMove(null, pound))
        assertTrue(repo.canMove(pound, null))
    }

    @Test
    fun aBookingDoesNotMoveToAnAreaWithAnotherCurrency() {
        val store = MemoryStore()
        val repo = Repository(store) { ZoneId.of("Europe/Berlin") }
        val euro = repo.saveHousehold(null, "Haushalt", "house", "#000000", BigDecimal.ZERO, currency = "EUR")
        val same = repo.saveHousehold(null, "Zweitwohnung", "house", "#000000", BigDecimal.ZERO, currency = "EUR")
        val pound = repo.saveHousehold(null, "Urlaub", "house", "#000000", BigDecimal.ZERO, currency = "GBP")
        repo.saveTransaction(null, euro, null, "Einkauf", BigDecimal(20), LocalDate.of(2026, 12, 1), "", TransactionType.EXPENSE)
        val booking = repo.snapshot().transactions.single()
        val before = store.all(Table.TRANSACTIONS)

        val error = assertThrows(AreaMoveError::class.java) {
            repo.saveTransaction(booking, pound, null, "Einkauf", BigDecimal(20), LocalDate.of(2026, 12, 1), "", TransactionType.EXPENSE)
        }
        assertEquals("Der andere Bereich hat eine andere Währung. Beträge werden nie umgerechnet, deshalb lässt sich hier nichts dorthin verschieben.", error.message)
        // Nichts geändert: dieselbe Buchung im selben Bereich.
        assertEquals(before, store.all(Table.TRANSACTIONS))
        assertEquals(euro, repo.snapshot().transactions.single().householdId)

        repo.saveTransaction(booking, same, null, "Einkauf", BigDecimal(20), LocalDate.of(2026, 12, 1), "", TransactionType.EXPENSE)
        assertEquals(same, repo.snapshot().transactions.single().householdId)
        // Eine neue Buchung darf in jeden Bereich.
        repo.saveTransaction(null, pound, null, "Hotel", BigDecimal(80), LocalDate.of(2026, 12, 1), "", TransactionType.EXPENSE)
        assertEquals(2, repo.snapshot().transactions.size)
        english {
            assertEquals(
                "The other area uses a different currency. Amounts are never converted, so nothing can be moved there.",
                AreaMoveError().message,
            )
        }
    }

    @Test
    fun aFixedCostAndASavingsGoalStayInTheirCurrency() {
        val store = MemoryStore()
        val repo = Repository(store) { ZoneId.of("Europe/Berlin") }
        val euro = repo.saveHousehold(null, "Haushalt", "house", "#000000", BigDecimal.ZERO, currency = "EUR")
        val pound = repo.saveHousehold(null, "Urlaub", "house", "#000000", BigDecimal.ZERO, currency = "GBP")
        repo.saveFixedCost(null, euro, null, "Miete", BigDecimal(500), Frequency.MONTHLY, Schedule.FIXED_DAY, LocalDate.of(2026, 1, 1), false, "")
        repo.saveGoal(null, euro, "Reise", false, BigDecimal(100), null, BigDecimal(10), "star", "#007AFF", false, LocalDate.of(2026, 12, 1), Frequency.MONTHLY, Schedule.FIXED_DAY)
        val cost = repo.snapshot().fixedCosts.single()
        val goal = repo.snapshot().goals.single()
        val before = Table.entries.associateWith { store.all(it) }

        assertThrows(AreaMoveError::class.java) {
            repo.saveFixedCost(cost, pound, null, "Miete", BigDecimal(600), Frequency.MONTHLY, Schedule.FIXED_DAY, LocalDate.of(2026, 1, 1), false, "")
        }
        assertThrows(AreaMoveError::class.java) {
            repo.saveGoal(goal, pound, "Neu", false, BigDecimal(100), null, BigDecimal(10), "star", "#007AFF", false, LocalDate.of(2026, 12, 1), Frequency.MONTHLY, Schedule.FIXED_DAY)
        }
        assertEquals(before, Table.entries.associateWith { store.all(it) })

        // Neue Einträge dürfen in jeden Bereich; der Bereich behält dann seine Währung.
        repo.saveFixedCost(null, pound, null, "Hotel", BigDecimal(80), Frequency.MONTHLY, Schedule.FIXED_DAY, LocalDate.of(2026, 1, 1), false, "")
        assertFalse(repo.canChangeCurrency(repo.area(pound)))
    }

    // MARK: - Abgleich

    private fun Device.firstArea() = repo.snapshot().households.first()
    private fun Device.setLocalCurrency(code: String) {
        val row = store.all(Table.HOUSEHOLDS).first()
        store.put(Table.HOUSEHOLDS, row + ("currency" to F.s(code)))
    }
    private fun FakeServer.currencyOf(id: String) = (tables.getValue(Table.HOUSEHOLDS)[id]?.get("currency") as? JsonPrimitive)?.content

    @Test
    fun aNewAreaIsMadeWithItsCurrencyAndAnotherDeviceTakesIt() = runTest {
        val server = FakeServer()
        val first = Device(server, "anna")
        val second = Device(server, "anna")
        val id = first.repo.saveHousehold(null, "Urlaub", "house", "#000000", BigDecimal.ZERO, currency = "GBP")
        first.sync()
        assertEquals("GBP", server.currencyOf(id))

        second.sync()
        assertEquals("GBP", second.firstArea().currency)
        // Nichts wird erneut gesendet.
        val writes = server.areaCurrencyWrites
        first.sync(); second.sync()
        assertEquals(writes, server.areaCurrencyWrites)
    }

    @Test
    fun theOwnerChangesTheCurrencyOfAnEmptyAreaOnAllDevices() = runTest {
        val server = FakeServer()
        val first = Device(server, "anna")
        val second = Device(server, "anna")
        val id = first.repo.saveHousehold(null, "Haushalt", "house", "#000000", BigDecimal.ZERO)
        first.sync(); second.sync()

        first.repo.setCurrency(id, "USD")
        val report = first.sync()
        assertEquals("USD", server.currencyOf(id))
        // Die Währung zählt nicht zu den Zeilen des Bereichs: kein Upload dafür.
        assertEquals(0, report.uploaded)
        second.sync()
        assertEquals("USD", second.firstArea().currency)
    }

    @Test
    fun areasOfEarlierVersionsGetTheirCurrencyFromTheOwnersDevice() = runTest {
        // Der Server hat den Standard für Bereiche vor der Spalte.
        val server = FakeServer()
        val first = Device(server, "anna")
        val second = Device(server, "anna")
        val id = first.repo.saveHousehold(null, "Haushalt", "house", "#000000", BigDecimal.ZERO)
        first.sync(); second.sync()
        // Die Übernahme auf dem Gerät des Besitzers hat dem Bereich gegeben, was die Person hatte.
        first.setLocalCurrency("USD")
        first.sync()
        assertEquals("USD", server.currencyOf(id))
        second.sync()
        assertEquals("USD", second.firstArea().currency)
    }

    @Test
    fun aMemberNeverChangesTheCurrencyOfSomeoneElsesArea() = runTest {
        val server = FakeServer()
        val owner = Device(server, "anna")
        val id = owner.repo.saveHousehold(null, "Gemeinsam", "house", "#000000", BigDecimal.ZERO, currency = "GBP")
        owner.sync()
        server.members.getValue(id) += "ben"
        val member = Device(server, "ben")
        member.sync()
        assertEquals("GBP", member.firstArea().currency)

        // Die Übernahme des Mitglieds hat die eigene Währung in die Kopie geschrieben.
        member.setLocalCurrency("USD")
        member.sync()
        assertEquals("GBP", member.firstArea().currency)
        assertEquals("GBP", server.currencyOf(id))
    }

    @Test
    fun aMemberTakesTheOwnersChangeLater() = runTest {
        val server = FakeServer()
        val owner = Device(server, "anna")
        val id = owner.repo.saveHousehold(null, "Gemeinsam", "house", "#000000", BigDecimal.ZERO)
        owner.sync()
        server.members.getValue(id) += "ben"
        val member = Device(server, "ben")
        member.sync()
        owner.repo.setCurrency(id, "CHF")
        owner.sync()
        member.sync()
        assertEquals("CHF", member.firstArea().currency)
    }

    @Test
    fun aServerWithoutTheColumnKeepsEverythingWorking() = runTest {
        val server = FakeServer().also { it.supportsAreaCurrency = false }
        val first = Device(server, "anna")
        val second = Device(server, "anna")
        val id = first.repo.saveHousehold(null, "Urlaub", "house", "#000000", BigDecimal.ZERO, currency = "GBP")
        first.sync()
        // Der Bereich ist da, ohne die Spalte, und nichts ist gescheitert.
        assertNotNull(server.tables.getValue(Table.HOUSEHOLDS)[id])
        assertNull(server.tables.getValue(Table.HOUSEHOLDS)[id]!!["currency"])
        second.sync()
        assertEquals("Urlaub", second.firstArea().name)
        // Jedes Gerät behält seinen Wert, der Bericht hat keine Probleme.
        val report = first.sync()
        assertTrue(report.problems.isEmpty())
        assertEquals("GBP", first.firstArea().currency)
        assertEquals(0, server.areaCurrencyWrites)
        // Nicht gleich wieder gefragt.
        val requests = server.areaCurrencyRequests
        first.sync()
        assertEquals(requests, server.areaCurrencyRequests)
        // Nach einer Stunde fragt der Abgleich wieder.
        first.clock = first.clock.plusSeconds(3_601)
        first.sync()
        assertEquals(requests + 1, server.areaCurrencyRequests)
    }

    @Test
    fun aCurrencyThisVersionDoesNotKnowIsLeftAlone() = runTest {
        val server = FakeServer()
        val first = Device(server, "anna")
        val id = first.repo.saveHousehold(null, "Haushalt", "house", "#000000", BigDecimal.ZERO, currency = "USD")
        first.sync()
        server.tables.getValue(Table.HOUSEHOLDS)[id]!!["currency"] = JsonPrimitive("JPY")
        first.sync()
        assertEquals("USD", first.firstArea().currency)
        assertEquals("JPY", server.currencyOf(id))
    }

    @Test
    fun theFirstContactTakesTheServersValueExceptForAChosenOne() = runTest {
        val server = FakeServer()
        val owner = Device(server, "anna")
        owner.repo.saveHousehold(null, "Haushalt", "house", "#000000", BigDecimal.ZERO, currency = "GBP")
        owner.sync()
        // Ein neues Gerät holt den Wert des Servers.
        val fresh = Device(server, "anna")
        fresh.sync()
        assertEquals("GBP", fresh.firstArea().currency)

        // Kennt der Server den Bereich mit dem Standard und hat das Gerät noch nichts abgeglichen, geht eine
        // gewählte Fremdwährung hoch.
        val other = FakeServer()
        val device = Device(other, "anna")
        val id = device.repo.saveHousehold(null, "Haushalt", "house", "#000000", BigDecimal.ZERO)
        device.sync()
        device.state = device.state.copy(areaCurrencies = null)
        device.setLocalCurrency("CHF")
        device.sync()
        assertEquals("CHF", other.currencyOf(id))

        // Ein Gerät, das Euro hat, übernimmt dagegen immer den Wert des Servers.
        val third = Device(other, "anna")
        third.sync()
        assertEquals("CHF", third.firstArea().currency)
    }

    @Test
    fun theCurrencyIsNotPartOfTheAreaRowsSoItNeverBlocksTheRest() = runTest {
        val server = FakeServer()
        val first = Device(server, "anna")
        val id = first.repo.saveHousehold(null, "Haushalt", "house", "#000000", BigDecimal.ZERO, currency = "GBP")
        first.sync()
        first.repo.saveHousehold(first.firstArea(), "Umbenannt", "house", "#000000", BigDecimal.ZERO)
        first.sync()
        assertEquals("Umbenannt", (server.tables.getValue(Table.HOUSEHOLDS)[id]!!["name"] as JsonPrimitive).content)
        assertEquals("GBP", first.firstArea().currency)
        // Auch eine Änderung nur an der Währung löst keinen Upload der Zeile aus.
        first.repo.setCurrency(id, "USD")
        assertEquals(0, first.sync().uploaded)
        assertEquals("USD", server.currencyOf(id))
    }

    // MARK: - Sicherung

    private val zone = ZoneId.of("Europe/Berlin")
    private val now = Instant.parse("2026-12-02T10:00:00Z")

    private fun withoutAreaCurrency(data: ByteArray, profileToo: Boolean = false): ByteArray {
        val root = Json.parseToJsonElement(String(data)).jsonObject
        fun strip(array: JsonElement?, key: String) = JsonArray(array!!.jsonArray.map { item -> JsonObject(item.jsonObject - key) })
        var changed = root + ("groups" to strip(root["groups"], "currencyRawValue"))
        if (profileToo) changed = changed + ("profiles" to strip(root["profiles"], "currencyRawValue"))
        return JsonObject(changed).toString().toByteArray()
    }

    @Test
    fun aBackupKeepsTheCurrencyOfEachArea() {
        val device = Device(FakeServer(), "me")
        device.repo.saveHousehold(null, "Haushalt", "house", "#000000", BigDecimal.ZERO, currency = "GBP")
        device.repo.saveHousehold(null, "Reise", "house", "#000000", BigDecimal.ZERO, currency = "AUD")
        val data = BackupCodec.export(device.store, { null }, BackupProfile("Anna", currency = "USD"), zone, now)
        val groups = Json.parseToJsonElement(String(data)).jsonObject["groups"]!!.jsonArray
        assertEquals(setOf("GBP", "AUD"), groups.map { it.jsonObject["currencyRawValue"]!!.jsonPrimitive.content }.toSet())
        val plan = BackupCodec.parse(data, zone)
        val byName = plan.rows.getValue(Table.HOUSEHOLDS).associate { it.str("name")!! to it.str("currency") }
        assertEquals(mapOf("Haushalt" to "GBP", "Reise" to "AUD"), byName)
        // Eine unbekannte Währung der Sicherung bleibt am Bereich, wie sie ist.
        val changed = String(data).replace("\"AUD\"", "\"JPY\"")
        val kept = BackupCodec.parse(changed.toByteArray(), zone).rows.getValue(Table.HOUSEHOLDS).associate { it.str("name")!! to it.str("currency") }
        assertEquals("JPY", kept["Reise"])
    }

    @Test
    fun anOlderBackupTakesTheCurrencyOfItsProfile() {
        val device = Device(FakeServer(), "me")
        device.repo.saveHousehold(null, "Haushalt", "house", "#000000", BigDecimal.ZERO, currency = "GBP")
        val data = BackupCodec.export(device.store, { null }, BackupProfile("Anna", currency = "CHF"), zone, now)
        // Eine Sicherung aus der Zeit vor der Währung je Bereich: die Bereiche haben kein `currencyRawValue`.
        val plan = BackupCodec.parse(withoutAreaCurrency(data), zone)
        assertEquals("CHF", plan.rows.getValue(Table.HOUSEHOLDS).single().str("currency"))
        assertEquals("CHF", plan.profile!!.currency)
        // Ohne Währung im Profil: Euro.
        val bare = BackupCodec.parse(withoutAreaCurrency(data, profileToo = true), zone)
        assertEquals("EUR", bare.rows.getValue(Table.HOUSEHOLDS).single().str("currency"))
    }

    @Test
    fun restoringABackupBringsTheCurrencyBack() {
        val device = Device(FakeServer(), "me")
        val id = device.repo.saveHousehold(null, "Haushalt", "house", "#000000", BigDecimal.ZERO, currency = "GBP")
        val plan = BackupCodec.parse(BackupCodec.export(device.store, { null }, BackupProfile("Anna"), zone, now), zone)
        val other = Device(FakeServer(), "me")
        BackupCodec.apply(plan, other.store)
        assertEquals("GBP", other.repo.snapshot().households.single { it.id == id }.currency)
    }
}
