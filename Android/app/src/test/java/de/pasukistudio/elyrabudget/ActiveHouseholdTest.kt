package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.Repository
import org.junit.Assert.assertEquals
import org.junit.Test
import java.math.BigDecimal

class ActiveHouseholdTest {
    @Test fun firstAreaReturnsWhenAllAreArchived() {
        val repo = Repository(MemoryStore())
        val first = repo.saveHousehold(null, "Haushalt", "house.fill", Repository.BRAND_HEX, BigDecimal.ZERO)
        val second = repo.saveHousehold(null, "Urlaub", "airplane", Repository.BRAND_HEX, BigDecimal.ZERO)
        repo.archiveHousehold(first, true)
        repo.archiveHousehold(second, true)

        repo.ensureAtLeastOneActiveHousehold()

        assertEquals(1, repo.snapshot().households.count { !it.isArchived })
    }
}
