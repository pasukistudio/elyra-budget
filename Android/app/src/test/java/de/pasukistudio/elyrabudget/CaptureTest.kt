package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.capture.CaptureInbox
import de.pasukistudio.elyrabudget.capture.MatchingBookings
import de.pasukistudio.elyrabudget.capture.PaymentAmount
import de.pasukistudio.elyrabudget.capture.PaymentInput
import de.pasukistudio.elyrabudget.capture.PaymentNotification
import de.pasukistudio.elyrabudget.capture.PaymentPrefill
import de.pasukistudio.elyrabudget.capture.PaymentQueue
import de.pasukistudio.elyrabudget.capture.ReceiptFacts
import de.pasukistudio.elyrabudget.capture.ReceiptInbox
import de.pasukistudio.elyrabudget.capture.ReceiptParser
import de.pasukistudio.elyrabudget.capture.ReceiptRecognizer
import de.pasukistudio.elyrabudget.data.Repository
import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.TransactionType
import de.pasukistudio.elyrabudget.sync.InvitationLink
import de.pasukistudio.elyrabudget.sync.ReceiptPath
import de.pasukistudio.elyrabudget.sync.SharingText
import de.pasukistudio.elyrabudget.ui.amountAfterAreaChange
import de.pasukistudio.elyrabudget.ui.captureEditor
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.io.IOException
import java.math.BigDecimal
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneOffset
import java.util.Locale

/** Zahlungen, Belege und Links von außen; Fälle wie `ElyraBudgetTests+Zahlung`, `+Beleg` und `InvitationLinkTests` in iOS. */
class CaptureTest {
    @get:Rule val folder = TemporaryFolder()

    private val today: LocalDate = LocalDate.of(2026, 12, 16)
    private val now = Instant.parse("2026-12-16T12:00:00Z").toEpochMilli()

    private fun entry(amount: String?, merchant: String? = "Kiosk", received: Long = now) =
        PaymentQueue.Entry(amount = amount, merchant = merchant, paidAt = received, received = received)

    private fun payment(amount: String?, merchant: String? = null) = PaymentPrefill.of(entry(amount, merchant))

    // MARK: - Betrag

    @Test
    fun amountReadsSignAndCode() {
        val cases = listOf(
            Triple("12,50 €", "12.50", setOf("EUR")), Triple("12,50\u00A0€", "12.50", setOf("EUR")), Triple("€12.50", "12.50", setOf("EUR")),
            Triple("1.234,56 EUR", "1234.56", setOf("EUR")), Triple("-€4,99", "4.99", setOf("EUR")), Triple("US$ 1,234.56", "1234.56", setOf("USD")),
            Triple("$4.99", "4.99", setOf("USD")), Triple("CHF 1’200.00", "1200", setOf("CHF")), Triple("Fr.12.50", "12.50", setOf("CHF")),
            Triple("12,50 Fr.", "12.50", setOf("CHF")), Triple("129 kr", "129", setOf("SEK", "NOK", "DKK")), Triple("12,50 zł", "12.50", setOf("PLN")),
            Triple("TRY 80,00", "80", emptySet()), Triple("R$ 10,00", "10", emptySet()), Triple("1.800 €", "1800", setOf("EUR")),
        )
        for ((text, value, currencies) in cases) {
            val amount = PaymentAmount.parse(text, Locale.GERMANY)
            assertEquals(text, 0, BigDecimal(value).compareTo(amount.value))
            assertEquals(text, currencies, amount.currencies)
        }
        assertEquals(setOf("AUD"), PaymentAmount.parse("$5", Locale.forLanguageTag("en-AU")).currencies)
        assertEquals(setOf("DKK"), PaymentAmount.parse("5 kr", Locale.forLanguageTag("da-DK")).currencies)
    }

    @Test
    fun amountsThatAreNone() {
        for (text in listOf("", "Betrag", "0,00 €", "1-2", "9999999999999", "12,50,1.2.3-4")) assertNull(text, PaymentAmount.parse(text).value)
        assertNull(PaymentAmount.parse("12,50").currencies)
    }

    @Test
    fun noticesSayWhatWasNotTakenOver() {
        val dollar = payment("$12.00", "Café")
        assertEquals(0, BigDecimal(12).compareTo(dollar.amountFor("USD")))
        assertNull(dollar.amountNotice("USD"))
        assertNull(dollar.amountFor("EUR"))
        assertTrue(dollar.amountNotice("EUR")!!.contains("umgerechnet wird nicht"))
        assertNotNull(payment("12,50").amountNotice("EUR"))
        assertNotNull(payment("abc").amountNotice("EUR"))
        assertNull(payment(null).amountNotice("EUR"))
    }

    @Test
    fun aPaidAmountOnlyStandsInItsCurrency() {
        val dollar = payment("$12.00")
        assertEquals("", amountAfterAreaChange("12,00", dollar, "EUR"))
        assertEquals("9,00", amountAfterAreaChange("9,00", dollar, "EUR"))
        assertEquals("12,00", amountAfterAreaChange("", dollar, "USD"))
    }

    // MARK: - Eingaben fremder Apps

    @Test
    fun inputIsCheckedAndCleaned() {
        val taken = PaymentInput.entry(mapOf("amount" to " 12,50 € ", "merchant" to "Kiosk\u202E\n am  Eck", "card" to "", "date" to "2026-12-15"), now, ZoneOffset.UTC)!!
        assertEquals("12,50 €", taken.amount)
        assertEquals("Kiosk am Eck", taken.merchant)
        assertNull(taken.card)
        assertEquals(Instant.parse("2026-12-15T12:00:00Z").toEpochMilli(), taken.paidAt)
        assertEquals(80, PaymentInput.entry(mapOf("merchant" to "x".repeat(300)), now)!!.merchant!!.length)
    }

    @Test
    fun numbersAreNotReadAsThousands() {
        assertEquals("1.23", PaymentInput.entry(mapOf("amount" to 1.234f), now)!!.amount)
        assertEquals("12.50", PaymentInput.entry(mapOf("amount" to 12.5), now)!!.amount)
        assertEquals("7.00", PaymentInput.entry(mapOf("amount" to 7), now)!!.amount)
    }

    @Test
    fun badInputIsRefused() {
        assertNull(PaymentInput.entry(emptyMap(), now))
        assertNull(PaymentInput.entry(mapOf("amount" to " ", "merchant" to "\u200B"), now))
        assertNull(PaymentInput.entry(mapOf("amount" to "1".repeat(33)), now))
        assertNull(PaymentInput.entry(mapOf("merchant" to "x".repeat(501)), now))
        assertNull(PaymentInput.entry(mapOf("amount" to listOf("5")), now))
        assertNull(PaymentInput.entry(mapOf("amount" to Double.NaN), now))
        assertNull(PaymentInput.entry(mapOf("amount" to 1e300), now))
    }

    @Test
    fun oddDatesBecomeNow() {
        fun paid(date: Any?) = PaymentInput.entry(mapOf("amount" to "5 €", "date" to date), now, ZoneOffset.UTC)!!.paidAt
        for (date in listOf("morgen", "1999-01-01", "2030-01-01", Double.POSITIVE_INFINITY, "9".repeat(400), "+999999999-12-31")) assertEquals("$date", now, paid(date))
        assertEquals(now - 60_000, paid((now - 60_000) / 1000))
        assertEquals(now - 60_000, paid("${now - 60_000}"))
        assertEquals(now - 60_000, paid("2026-12-16T12:59:00+01:00"))
    }

    // MARK: - Vormerken

    private fun inbox(queue: PaymentQueue, receipts: ReceiptInbox = ReceiptInbox(File(folder.root, "belege"))) =
        CaptureInbox(queue, receipts, read = { ReceiptFacts(total = BigDecimal("10.02"), currency = "EUR") })

    @Test
    fun notedPaymentsComeBackUntilTheirEditorIsClosed() = runTest {
        val queue = PaymentQueue(File(folder.root, "queue.json"))
        val locked = inbox(queue)
        assertTrue(locked.record(entry("3,20 €")))
        assertTrue(locked.record(entry("3,20 €", received = now + 60_000)))
        // Die App wurde dazwischen beendet: Ein neuer Eingang findet beide, auch nach zweimal Laden nur einmal.
        val later = inbox(queue)
        later.load()
        later.load()
        assertEquals(2, later.pending.value.size)
        assertEquals(2, queue.entries().size)
        later.finish(later.pending.value.first())
        assertEquals(1, later.pending.value.size)
        assertEquals(1, queue.entries().size)
    }

    @Test
    fun repeatsAndFloodsAreDropped() {
        val queue = PaymentQueue(File(folder.root, "queue.json"))
        assertTrue(queue.append(entry("5 €")))
        assertFalse(queue.append(entry("5 €", received = now + 2_000)))
        assertTrue(queue.append(entry("6 €", received = now + 3_000)))
        assertTrue(queue.append(entry(null)))
        assertTrue(queue.append(entry(null)))
        repeat(100) { queue.append(entry("${it + 10} €")) }
        assertEquals(PaymentQueue.MAX_WAITING, queue.entries().size)
    }

    @Test
    fun anUnreadableQueueIsNotWrittenOver() {
        val file = File(folder.root, "queue.json").apply { writeText("kaputt") }
        assertThrows(IOException::class.java) { PaymentQueue(file).append(entry("5 €")) }
        assertEquals("kaputt", file.readText())
    }

    @Test
    fun theNotificationNamesWhatIsKnown() {
        assertEquals("12,50 € bei Kiosk vorgemerkt", PaymentNotification.title(entry("12,50 €")))
        assertEquals("12,50 € vorgemerkt", PaymentNotification.title(entry("12,50 €", null)))
        assertEquals("Zahlung bei Kiosk vorgemerkt", PaymentNotification.title(entry("Gewonnen!")))
        assertEquals("Zahlung vorgemerkt", PaymentNotification.title(entry("abc", null)))
    }

    // MARK: - Belege

    private val supermarket = listOf(
        "GLOBUS", "Musterstraße 1", "12345 Musterstadt", "EUR", "Vollmilch 1,19", "Bananen 1,234 kg x 1,69 EUR/kg 2,09", "Pfand 0,25",
        "Kaffee 6,99", "Zwischensumme 10,52", "Rabatt -0,50", "SUMME EUR 10,02", "Bar 20,00", "Rückgeld 9,98",
        "MwSt 7% Netto 9,36 Steuer 0,66 Brutto 10,02", "Datum: 12.12.2026 18:03 Uhr", "Coupon gültig bis 31.12.2026",
    )

    @Test
    fun aReceiptGivesTotalDateAndMerchant() {
        assertEquals(ReceiptFacts("Globus", BigDecimal("10.02"), "EUR", LocalDate.of(2026, 12, 12)), ReceiptParser.parse(supermarket, today))
        assertEquals(ReceiptFacts(), ReceiptParser.parse(listOf("12345", "4,99", "gültig bis 01.01.2026"), today))
        assertEquals(LocalDate.of(2026, 12, 5), ReceiptParser.parse(listOf("Datum: 05.12. 2026 18:03 Uhr"), today).date)
        assertEquals("CHF", ReceiptParser.parse(listOf("Total CHF 23.45", "EUR 24.10"), today).currency)
    }

    @Test
    fun totals() {
        val cases = listOf(
            listOf("Summe 23,45", "zu zahlen 21,45") to "21.45", listOf("Gesamtbetrag: 1.234,56 €") to "1234.56", listOf("Total $1,234.56") to "1234.56",
            listOf("SUMME", "15,80 €") to "15.80", listOf("Gegeben Summe 50,00", "Gesamt 12,30", "Rückgeld 37,70") to "12.30",
            listOf("Girocard", "Betrag EUR 8,40") to "8.40", listOf("Betrag EUR 30,00", "Summe 10,00") to "10.00", listOf("Summe 3 Artikel 7,77") to "7.77",
            listOf("Summe 19% 4,99") to "4.99", listOf("COLGATE TOTAL 2,95", "SUMME 8,40") to "8.40", listOf("Pfand gesamt 3,30", "Summe 18,30") to "18.30",
            listOf("Gesamtersparnis 2,00", "Gesamt Mehrwertsteuer 1,10", "Summe 9,00") to "9.00", listOf("Gesamtbetrag inkl. 19% MwSt. 23,80") to "23.80",
            listOf("Total CHF 1'234.56") to "1234.56",
        )
        for ((lines, total) in cases) assertEquals("$lines", BigDecimal(total), ReceiptParser.total(lines))
        val unclear = listOf(
            listOf("Milch 1,19", "Bar 20,00", "Rückgeld 18,81"), listOf("Summe MwSt 1,23", "Gegeben 10,00"), listOf("Summe 12.12.2026"),
            listOf("Summe -4,00"), emptyList(),
        )
        for (lines in unclear) assertNull("$lines", ReceiptParser.total(lines))
    }

    @Test
    fun piecesAtOneHeightBecomeALine() {
        val rows = ReceiptRecognizer.rows(
            listOf(
                ReceiptRecognizer.Piece("10,02", 700f, 501f, 20f), ReceiptRecognizer.Piece("SUMME", 100f, 500f, 20f), ReceiptRecognizer.Piece("Kopf", 100f, 100f, 20f),
            ),
        )
        assertEquals(listOf("Kopf", "SUMME 10,02"), rows)
    }

    @Test
    fun sharedReceiptsWaitInTheInbox() = runTest {
        val receipts = ReceiptInbox(File(folder.root, "belege"))
        val inbox = inbox(PaymentQueue(File(folder.root, "queue.json")), receipts)
        inbox.share(byteArrayOf(1))
        val shown = inbox.pending.value.single()
        assertEquals(BigDecimal("10.02"), shown.amountFor("EUR"))
        assertFalse(shown.dateRecognized)
        // Nur Dateien des Eingangs.
        val other = folder.newFile("fremd")
        receipts.remove(other)
        assertTrue(other.exists())
        inbox.finish(shown)
        assertTrue(receipts.files().isEmpty())
        inbox.share(null)
        assertTrue(inbox.refused.value)
        repeat(ReceiptInbox.MAX_WAITING) { receipts.add(byteArrayOf(1)) }
        assertThrows(IOException::class.java) { receipts.add(byteArrayOf(1)) }
    }

    @Test
    fun aFileThatIsTooLargeIsNotRead() {
        assertNull(ReceiptInbox.limited(ByteArray(11).inputStream(), 10))
        assertEquals(10, ReceiptInbox.limited(ByteArray(10).inputStream(), 10)!!.size)
    }

    // MARK: - Bereich, Budget und vorhandene Buchungen

    @Test
    fun areaBudgetAndMatchesFollowThePayment() {
        val store = MemoryStore()
        val repo = Repository(store)
        val euro = repo.saveHousehold(null, "Privat", "house.fill", "#34C759", BigDecimal.ZERO, currency = "EUR")
        val dollar = repo.saveHousehold(null, "Reise", "house.fill", "#34C759", BigDecimal.ZERO, currency = "USD")
        repo.saveBudget(null, euro, "Essen", "cart.fill", "#34C759", BigDecimal.ZERO, true)
        val food = repo.snapshot().budgets.first { it.name == "Essen" }.id
        fun spend(title: String, amount: String, days: Long, type: TransactionType = TransactionType.EXPENSE, budget: String? = null) =
            repo.saveTransaction(null, euro, budget, title, BigDecimal(amount), today.plusDays(days), "", type)
        spend("REWE", "10.02", -2, budget = food)
        spend("selber Tag", "10.02", 0)
        spend("zu alt", "10.02", -4)
        spend("anderer Betrag", "10.03", 0)
        spend("Einnahme", "10.02", 0, TransactionType.INCOME)
        val snapshot = repo.snapshot()
        val selected = snapshot.household(dollar)!!

        val editor = captureEditor(payment("10,02 €", "rewe"), selected, snapshot, null)
        assertEquals(euro, editor.household)
        assertEquals(food, editor.budgetId)
        assertEquals(dollar, captureEditor(payment("5"), selected, snapshot, null).household)
        assertEquals(dollar, captureEditor(payment("5 £"), selected, snapshot, null).household)
        assertNull(captureEditor(payment("5 £"), selected, snapshot, null).amount)

        val found = MatchingBookings.find(BigDecimal("10.02"), today, "EUR", snapshot)
        assertEquals(listOf("selber Tag", "REWE"), found.map { it.title })
        assertTrue(MatchingBookings.find(BigDecimal("10.02"), today, "USD", snapshot).isEmpty())

        val target = found.first()
        val path = ReceiptPath.make(euro, target.id, "a.jpg")
        assertFalse(repo.attachReceipt(target.id, ReceiptPath.make(euro, "fremd", "a.jpg")))
        assertTrue(repo.attachReceipt(target.id, path))
        // Ein vorhandener Beleg wird nie ersetzt.
        assertFalse(repo.attachReceipt(target.id, ReceiptPath.make(euro, target.id, "b.jpg")))
        val after = repo.snapshot().transactions.first { it.id == target.id }
        assertEquals(target.copy(receiptPath = path), after)
        assertEquals(5, store.all(Table.TRANSACTIONS).size)
    }

    // MARK: - Einladungslink

    @Test
    fun theLinkGivesItsCodeBackAndNothingElseDoes() {
        val link = InvitationLink.url("abcd-efgh-jklm")
        assertEquals("https://pasukistudio.de/budget/join/?code=ABCDEFGHJKLM", link)
        assertEquals("ABCDEFGHJKLM", InvitationLink.code(link))
        val base = "https://pasukistudio.de/budget/join/?code=ABCDEFGHJKLM"
        val refused = listOf(
            base.replace("https", "http"), base.replace("https", "elyrabudget"), base.replace(".de/", ".de.example.com/"), base.replace("//", "//www."),
            base.replace(".de/", ".de:8443/"), base.replace("//", "//someone@"), base.replace("//", "//someone:secret@"),
            "https://example.com@evil.test/budget/join/?code=ABCDEFGHJKLM", base.replace("join/", "join"), base.replace("budget", "vita"),
            base.replace("join/", "join/../join/"), base.replace("join", "%6Aoin"), "$base#x", "$base&next=1", "$base&code=ABCDEFGHJKLM", "$base\n",
            base.replace("code", "Code"), base.lowercase(), base.replace("ABCDEFGHJKLM", "ABCD-EFGH-JKLM"), base.dropLast(1), base + "N",
            base.dropLast(1) + "0", base.dropLast(1) + "I", base.replace("=A", "=%41"), base.replace("=A", "=%D0%90"), base.substringBefore("ABC"), base.substringBefore("?"), "",
        )
        for (text in refused) assertNull(text, InvitationLink.code(text))
    }

    @Test
    fun theInvitationCarriesLinkAndCode() {
        val text = SharingText.invitation("WG", "ABCD-EFGH-JKLM")
        assertTrue(text.contains("„WG“ ein: https://pasukistudio.de/budget/join/?code=ABCDEFGHJKLM\n"))
        assertTrue(text.contains("diesen Code ein: ABCD-EFGH-JKLM"))
    }
}
