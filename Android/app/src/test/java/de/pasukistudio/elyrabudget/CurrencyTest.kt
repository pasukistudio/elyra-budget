package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.AppSettings.Companion.merged
import de.pasukistudio.elyrabudget.data.BackupCodec
import de.pasukistudio.elyrabudget.data.BackupProfile
import de.pasukistudio.elyrabudget.data.Currencies
import de.pasukistudio.elyrabudget.data.Snapshot
import de.pasukistudio.elyrabudget.data.Household
import de.pasukistudio.elyrabudget.data.TransactionCsv
import de.pasukistudio.elyrabudget.data.TransactionPdf
import de.pasukistudio.elyrabudget.data.TransactionType
import de.pasukistudio.elyrabudget.data.Tx
import de.pasukistudio.elyrabudget.notify.NotificationPlanner
import de.pasukistudio.elyrabudget.notify.NotifyConfig
import de.pasukistudio.elyrabudget.sync.AccountTable
import de.pasukistudio.elyrabudget.sync.SyncEngine
import de.pasukistudio.elyrabudget.sync.SyncState
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import de.pasukistudio.elyrabudget.data.setCurrency
import org.junit.Test
import java.math.BigDecimal
import java.time.Instant
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.ZoneId

/** Die Währung läuft wie auf iOS (Paket H12) über den Abgleich und gilt in Sicherung, Mitteilungen und Export. */
class CurrencyTest {
    private val zone = ZoneId.of("Europe/Berlin")

    /** Einstellungen mit den Regeln von `AppSettings`, nur ohne Android. */
    private class RealSettings(var values: AppSettings.Values = AppSettings.Values()) : SyncEngine.SettingsSource {
        override fun read(table: AccountTable) = AppSettings.columns(values, table)
        override fun isDefault(table: AccountTable, values: Map<String, String>) = AppSettings.isUntouched(table, values)
        override fun untouched(table: AccountTable) = AppSettings.columns(AppSettings.Values(), table)
        override fun write(table: AccountTable, values: Map<String, String>) { this.values = this.values.merged(table, values) }
    }

    private class Phone(val server: FakeServer, val user: String = "anna") {
        val device = Device(server, user)
        val settings = RealSettings()
        suspend fun sync() = SyncEngine(device.store, server.backend(user), settings, object : de.pasukistudio.elyrabudget.sync.ReceiptFiles {
            override fun read(path: String) = null
        }, device.state) { device.state = it }.let { engine -> engine.sync().also { device.state = engine.currentState } }
    }

    @Test
    fun currencyBelongsToUserSettings() {
        assertTrue("currency" in AccountTable.USER_SETTINGS.columns)
        assertEquals("EUR", AppSettings.columns(AppSettings.Values(), AccountTable.USER_SETTINGS)["currency"])
        assertTrue(AppSettings.isUntouched(AccountTable.USER_SETTINGS, AppSettings.columns(AppSettings.Values(), AccountTable.USER_SETTINGS)))
        assertTrue(!AppSettings.isUntouched(AccountTable.USER_SETTINGS, AppSettings.columns(AppSettings.Values(currency = "USD"), AccountTable.USER_SETTINGS)))
    }

    @Test
    fun currencyTravelsThereAndBack() = runTest {
        val server = FakeServer()
        val a = Phone(server)
        a.settings.values = a.settings.values.copy(currency = "CHF")
        a.sync()
        assertEquals("CHF", server.account["anna/user_settings"]!!["currency"])

        val b = Phone(server)
        b.sync()
        assertEquals("CHF", b.settings.values.currency)

        b.settings.values = b.settings.values.copy(currency = "GBP")
        b.sync()
        a.sync()
        assertEquals("GBP", a.settings.values.currency)
    }

    @Test
    fun aLocalChangeWinsOverTheAccount() = runTest {
        val server = FakeServer()
        val a = Phone(server)
        a.settings.values = a.settings.values.copy(currency = "USD")
        a.sync()
        val b = Phone(server)
        b.sync()
        // Beide ändern; das Gerät, das zuerst abgleicht, bestimmt den Stand des Kontos.
        a.settings.values = a.settings.values.copy(currency = "GBP")
        b.settings.values = b.settings.values.copy(currency = "CHF")
        a.sync()
        b.sync() // eine lokale Änderung seit dem letzten Abgleich gewinnt
        assertEquals("CHF", server.account["anna/user_settings"]!!["currency"])
        a.sync()
        assertEquals("CHF", a.settings.values.currency)
    }

    @Test
    fun unknownServerCodeLeavesTheLocalCurrency() = runTest {
        val server = FakeServer()
        server.account["anna/user_settings"] = mutableMapOf(
            "appearance" to "dark", "accent_color" to "green", "custom_accent_hex" to "#007AFF", "currency" to "JPY",
        )
        val phone = Phone(server)
        phone.settings.values = phone.settings.values.copy(currency = "USD")
        phone.sync()
        assertEquals("USD", phone.settings.values.currency)
        // Die übrigen Spalten kommen trotzdem an.
        assertEquals("dark", phone.settings.values.appearance)
        assertEquals("green", phone.settings.values.accent)
    }

    @Test
    fun oldStateWithoutCurrencyColumnKeepsAccountCurrency() = runTest {
        val server = FakeServer()
        server.account["anna/user_settings"] = mutableMapOf(
            "appearance" to "system", "accent_color" to "blue", "custom_accent_hex" to "#007AFF", "currency" to "CHF",
        )
        val phone = Phone(server)
        // Ein Stand von vor dieser Version kennt die Spalte nicht.
        phone.device.state = SyncState(account = mutableMapOf(
            "user_settings" to mapOf("appearance" to "system", "accent_color" to "blue", "custom_accent_hex" to "#007AFF"),
        ))
        phone.sync()
        assertEquals("CHF", phone.settings.values.currency)
        assertEquals("CHF", server.account["anna/user_settings"]!!["currency"])
    }

    @Test
    fun oldStateKeepsALocalChoice() = runTest {
        val server = FakeServer()
        server.account["anna/user_settings"] = mutableMapOf(
            "appearance" to "system", "accent_color" to "blue", "custom_accent_hex" to "#007AFF", "currency" to "EUR",
        )
        val phone = Phone(server)
        phone.settings.values = phone.settings.values.copy(currency = "USD")
        phone.device.state = SyncState(account = mutableMapOf(
            "user_settings" to mapOf("appearance" to "system", "accent_color" to "blue", "custom_accent_hex" to "#007AFF"),
        ))
        phone.sync()
        assertEquals("USD", server.account["anna/user_settings"]!!["currency"])
    }

    // MARK: Sicherung

    private val now = Instant.parse("2026-12-02T10:00:00Z")

    @Test
    fun backupKeepsTheCurrency() {
        for (code in listOf("EUR", "USD", "GBP", "CHF")) {
            val d = Device(FakeServer(), "me")
            d.repo.ensureDefaultHousehold()
            val data = BackupCodec.export(d.store, { null }, BackupProfile("Pascal", currency = code), zone, now)
            assertTrue(Regex("\"currencyRawValue\"\\s*:\\s*\"$code\"").containsMatchIn(String(data)))
            assertEquals(code, BackupCodec.parse(data, zone).profile!!.currency)
        }
    }

    @Test
    fun backupWithUnknownCurrencyRestoresNone() {
        val d = Device(FakeServer(), "me")
        d.repo.ensureDefaultHousehold()
        val data = BackupCodec.export(d.store, { null }, BackupProfile("Pascal", currency = "USD"), zone, now)
        val changed = String(data).replace(Regex("(\"currencyRawValue\"\\s*:\\s*)\"USD\""), "$1\"JPY\"")
        assertNull(BackupCodec.parse(changed.toByteArray(), zone).profile!!.currency)
    }

    // MARK: Mitteilungen, Export

    private fun norm(text: String) = text.replace('\u00A0', ' ')

    @Test
    fun moneyFollowsTheCurrency() {
        assertEquals("1.800,00 CHF", norm(Currencies.format(BigDecimal("1800"), "CHF")))
        assertEquals("12,50 £", norm(Currencies.format(BigDecimal("12.5"), "GBP")))
        // Unbekannt fällt auf Euro.
        assertEquals("1,00 €", norm(Currencies.format(BigDecimal.ONE, "JPY")))
        assertEquals("$", Currencies.symbol("USD"))
        assertEquals("€", Currencies.symbol(null))
    }

    @Test
    fun notificationTextUsesTheCurrency() {
        // Die Währung des Bereichs gilt; die der Einstellung nur ohne Bereich.
        val area = Household("h", "Persönlich", "person.fill", "#000000", 0, false, BigDecimal.ZERO, 70, 100, currency = "USD")
        val today = LocalDate.of(2026, 12, 2)
        val tx = Tx(
            "a", "h", null, "Einkauf", BigDecimal(10), today.atTime(10, 0).atZone(zone).toInstant(), "", TransactionType.EXPENSE,
            null, null, null, null, null,
        )
        val config = NotifyConfig(dailyDigest = true, currency = "USD")
        val items = NotificationPlanner.plan(Snapshot(households = listOf(area), transactions = listOf(tx)), config, true, LocalDateTime.of(2026, 12, 2, 12, 0))
        val body = items.single { it.title == "Dein Tagesüberblick" }.body
        assertEquals("Heute: 1 Buchung, Ausgaben ${NotificationPlanner.money(BigDecimal(10), "USD")}.", body)
        assertTrue(norm(body).contains("10,00 $"))
    }

    @Test
    fun csvAndPdfUseTheCurrency() {
        val d = Device(FakeServer(), "me")
        d.repo.ensureDefaultHousehold()
        val household = d.repo.snapshot().households.first().id
        d.repo.setCurrency(household, "CHF")
        d.repo.saveTransaction(null, household, null, "Kaffee", BigDecimal("3.50"), LocalDate.of(2026, 12, 2), "", TransactionType.EXPENSE)
        val snapshot = d.repo.snapshot()
        val csv = TransactionCsv.export(snapshot.transactions, snapshot, zone, "CHF")
        assertTrue(csv.lines()[1].contains(";CHF;"))
        val lines = TransactionPdf.layout(snapshot.transactions, "Dezember 2026", zone, "CHF") { snapshot.household(it)?.currency }[0]
        assertTrue(lines[2].text.contains("CHF"))
        assertTrue(!lines[2].text.contains("EUR"))
    }
}
