package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.ui.IconSearch
import de.pasukistudio.elyrabudget.ui.Icons2
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class IconSearchTest {
    @Test fun findsByKeywordIgnoringCaseAndUmlauts() {
        assertTrue("cart.fill" in IconSearch.matching("einkaufe", "de"))
        assertTrue("cart.fill" in IconSearch.matching("  EINKÄUFE ", "de"))
        assertTrue("house.fill" in IconSearch.matching("rent", "en"))
        assertEquals(emptyList<String>(), IconSearch.matching("xyzxyz", "de"))
    }

    @Test fun emptySearchShowsEveryIconOnce() {
        val all = IconSearch.matching("", "de")
        assertEquals(all.size, all.toSet().size)
        assertTrue(all.containsAll(Icons2.map.keys))
    }
}
