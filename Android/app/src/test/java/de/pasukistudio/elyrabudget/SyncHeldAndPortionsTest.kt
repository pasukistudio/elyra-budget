package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.sync.ReceiptFiles
import de.pasukistudio.elyrabudget.sync.ReceiptPath
import de.pasukistudio.elyrabudget.sync.SyncBackend
import de.pasukistudio.elyrabudget.sync.SyncEngine
import de.pasukistudio.elyrabudget.sync.SyncReport
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.math.BigDecimal
import java.time.LocalDate
import de.pasukistudio.elyrabudget.data.TransactionType

class SyncHeldAndPortionsTest {
    private fun Device.household(): String = repo.snapshot().households.first().id

    private fun Device.add(count: Int) {
        val h = household()
        repeat(count) {
            repo.saveTransaction(null, h, null, "Eintrag $it", BigDecimal("1.00"), LocalDate.of(2026, 12, 1), "", TransactionType.EXPENSE)
        }
    }

    private fun Device.deleteSome(count: Int) {
        repo.snapshot().transactions.take(count).forEach { repo.deleteTransaction(it.id) }
    }

    /** Ein Abgleich über einen Server, der die Anfragen mitzählt und auf Wunsch abbricht. */
    private suspend fun Device.syncVia(
        upserts: MutableList<Int> = mutableListOf(),
        deletions: MutableList<Int> = mutableListOf(),
        failOnUpsert: Int? = null,
    ): SyncReport {
        val inner = server.backend(user)
        val counting = object : SyncBackend by inner {
            override suspend fun upsert(rows: List<de.pasukistudio.elyrabudget.data.Row>, table: Table) {
                if (table == Table.TRANSACTIONS) {
                    if (failOnUpsert != null && upserts.size + 1 == failOnUpsert) throw java.io.IOException("Abbruch")
                    upserts += rows.size
                }
                inner.upsert(rows, table)
            }
            override suspend fun markDeleted(ids: List<String>, table: Table) {
                if (table == Table.TRANSACTIONS) deletions += ids.size
                inner.markDeleted(ids, table)
            }
        }
        val engine = SyncEngine(store, counting, settings, object : ReceiptFiles { override fun read(path: String) = files[path] }, state) { state = it }
        return engine.sync().also { state = engine.currentState }
    }

    private fun serverDeleted(server: FakeServer) =
        server.tables.getValue(Table.TRANSACTIONS).values.count { (it["deleted_at"] as? kotlinx.serialization.json.JsonPrimitive)?.content != null && it["deleted_at"] !is kotlinx.serialization.json.JsonNull }

    @Test
    fun manyDeletionsAreHeldAndCanBeConfirmed() = runTest {
        val server = FakeServer()
        val a = Device(server, "anna")
        a.repo.ensureDefaultHousehold()
        a.add(30)
        a.sync()
        a.deleteSome(25)

        val report = a.sync()
        assertEquals(1, report.heldDeletions.size)
        assertEquals(25, report.heldDeletions.single().count)
        assertEquals(a.household(), report.heldDeletions.single().id)
        assertEquals(0, serverDeleted(server))
        // Bleibt angehalten, bis die Person entscheidet.
        assertEquals(1, a.sync().heldDeletions.size)

        SyncEngine.allowDeletions(a.state, a.household(), 25)
        val done = a.sync()
        assertTrue(done.heldDeletions.isEmpty())
        assertEquals(25, done.deletedRemotely)
        assertEquals(25, serverDeleted(server))
        assertNull(a.state.households.getValue(a.household()).allowedDeletions)
    }

    @Test
    fun confirmationDoesNotCoverMoreDeletionsThanConfirmed() = runTest {
        val server = FakeServer()
        val a = Device(server, "anna")
        a.repo.ensureDefaultHousehold()
        a.add(40)
        a.sync()
        a.deleteSome(25)
        a.sync()
        SyncEngine.allowDeletions(a.state, a.household(), 25)
        a.repo.snapshot().transactions.take(5).forEach { a.repo.deleteTransaction(it.id) }
        // 30 statt der bestätigten 25: wieder angehalten.
        assertEquals(1, a.sync().heldDeletions.size)
    }

    @Test
    fun missingEntriesCanComeBackFromTheAccount() = runTest {
        val server = FakeServer()
        val a = Device(server, "anna")
        a.repo.ensureDefaultHousehold()
        a.add(30)
        a.sync()
        a.deleteSome(25)
        assertEquals(1, a.sync().heldDeletions.size)

        SyncEngine.restoreMissing(a.store, a.state, a.household())
        val report = a.sync()
        assertTrue(report.heldDeletions.isEmpty())
        assertEquals(30, a.repo.snapshot().transactions.size)
        assertEquals(0, serverDeleted(server))
    }

    @Test
    fun largeUploadsGoInPortionsAndResumeAfterAnInterruption() = runTest {
        val server = FakeServer()
        val a = Device(server, "anna")
        a.repo.ensureDefaultHousehold()
        a.add(1100)

        val sizes = mutableListOf<Int>()
        // Ein Fehler hält den Bereich an, wird aber im Bericht gemeldet.
        assertTrue(a.syncVia(sizes, failOnUpsert = 3).problems.isNotEmpty())
        assertEquals(listOf(500, 500), sizes)
        // Die zwei fertigen Portionen sind gemerkt.
        assertEquals(1000, a.state.households.getValue(a.household()).fingerprints.keys.count { it.startsWith("transactions/") })

        val rest = mutableListOf<Int>()
        a.syncVia(rest)
        assertEquals(listOf(100), rest)
        assertEquals(1100, server.tables.getValue(Table.TRANSACTIONS).size)
        assertEquals(0, a.syncVia().uploaded)
    }

    @Test
    fun largeDeletionsGoInPortions() = runTest {
        val server = FakeServer()
        val a = Device(server, "anna")
        a.repo.ensureDefaultHousehold()
        a.add(250)
        a.sync()
        a.repo.snapshot().transactions.take(230).forEach { a.repo.deleteTransaction(it.id) }
        SyncEngine.allowDeletions(a.state, a.household(), 230)
        val deletions = mutableListOf<Int>()
        a.syncVia(deletions = deletions)
        assertEquals(listOf(100, 100, 30), deletions)
        assertEquals(230, serverDeleted(server))
    }

    @Test
    fun foreignReceiptPathIsNotTakenButOwnIs() = runTest {
        val server = FakeServer()
        val a = Device(server, "anna")
        a.repo.ensureDefaultHousehold()
        val h = a.household()
        val own = "11111111-1111-1111-1111-111111111111"
        val other = "22222222-2222-2222-2222-222222222222"
        val ownPath = ReceiptPath.make(h, own, "a.jpg")
        val foreignPath = ReceiptPath.make(h, own, "b.jpg") // gehört zur Buchung 1, nicht zu 2
        a.files[ownPath] = byteArrayOf(1, 2, 3)
        a.files[foreignPath] = byteArrayOf(4, 5, 6)
        a.repo.saveTransaction(null, h, null, "Eigener", BigDecimal("5"), LocalDate.of(2026, 12, 1), "", TransactionType.EXPENSE, ownPath, own)
        a.repo.saveTransaction(null, h, null, "Fremder", BigDecimal("5"), LocalDate.of(2026, 12, 1), "", TransactionType.EXPENSE, foreignPath, other)
        a.sync()
        assertTrue(server.storage.containsKey(ownPath))

        val b = Device(server, "anna")
        val report = b.sync()
        assertTrue(report.problems.isEmpty())
        val byTitle = b.repo.snapshot().transactions.associateBy { it.title }
        assertEquals(ownPath, byTitle.getValue("Eigener").receiptPath)
        assertNull(byTitle.getValue("Fremder").receiptPath)
        // Und der Rest der Zeile kam an.
        assertEquals(0, BigDecimal("5").compareTo(byTitle.getValue("Fremder").amount))
    }

    @Test
    fun receiptPathShape() {
        val h = "AAAAAAAA-1111-2222-3333-444444444444"
        val t = "BBBBBBBB-1111-2222-3333-444444444444"
        val path = ReceiptPath.make(h, t, "x.pdf")
        assertTrue(ReceiptPath.belongs(path, h, t))
        assertTrue(!ReceiptPath.belongs(path, h, "cccccccc-1111-2222-3333-444444444444"))
        assertTrue(!ReceiptPath.belongs("$path/extra", h, t))
        assertTrue(!ReceiptPath.belongs("${h.lowercase()}/${t.lowercase()}/", h, t))
        assertTrue(!ReceiptPath.belongs("../${t.lowercase()}/eA", h, t))
    }
}
