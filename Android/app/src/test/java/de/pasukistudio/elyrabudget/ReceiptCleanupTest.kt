package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.ReceiptStore
import de.pasukistudio.elyrabudget.data.isSafeReceiptName
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ReceiptCleanupTest {
    private val a = "h/a/beleg-a.jpg"
    private val b = "h/b/beleg-b.jpg"
    private val c = "h/c/beleg-c.pdf"
    private fun names(vararg paths: String) = paths.map(ReceiptStore::fileName)

    @Test fun onlyFilesNoBookingNamesAreStale() {
        val stale = ReceiptStore.staleNames(names(a, b, c), setOf(a, c))
        assertEquals(names(b), stale)
    }

    @Test fun nothingIsDeletedWhenNoBookingNamesAReceipt() {
        assertTrue(ReceiptStore.staleNames(names(a, b), emptySet()).isEmpty())
    }

    @Test fun pendingReceiptsStay() {
        val stale = ReceiptStore.staleNames(names(a, b), setOf(a), keep = setOf(b))
        assertTrue(stale.isEmpty())
    }

    @Test fun foreignFilesInTheFolderAreRemovedToo() {
        assertEquals(listOf("stray"), ReceiptStore.staleNames(names(a) + "stray", setOf(a)))
    }

    @Test fun fileNameStaysInsideTheFolder() {
        val name = ReceiptStore.fileName("h/t/../../x")
        assertTrue(name.matches(Regex("[0-9a-f]{64}")))
    }

    @Test fun receiptNamesWithPathPartsAreRejected() {
        assertTrue(isSafeReceiptName("Beleg.jpg"))
        assertFalse(isSafeReceiptName(""))
        assertFalse(isSafeReceiptName("."))
        assertFalse(isSafeReceiptName(".."))
        assertFalse(isSafeReceiptName("../x"))
        assertFalse(isSafeReceiptName("a\u0000b.jpg"))
    }
}
