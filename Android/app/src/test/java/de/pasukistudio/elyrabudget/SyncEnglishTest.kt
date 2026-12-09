package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.sync.AccountAreaStatus
import de.pasukistudio.elyrabudget.sync.AccountRemovalText
import de.pasukistudio.elyrabudget.sync.SharingText
import de.pasukistudio.elyrabudget.sync.TooManyDeletions
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Test

class SyncEnglishTest {
    @After fun reset() { TestTextSource.language = "de" }

    @Test fun deutscheTexte() {
        assertEquals("Der Code stimmt nicht oder ist abgelaufen. Lass dir einen neuen geben.", SharingText.problem("invitation invalid or expired"))
        assertEquals("Abgleich von „A“ angehalten: 5 Einträge würden auf einmal gelöscht.", TooManyDeletions("h", "A", 5).message)
    }

    @Test fun englischeTexte() {
        TestTextSource.language = "en"
        assertEquals("The code is incorrect or has expired. Ask for a new one.", SharingText.problem("invitation invalid or expired"))
        assertEquals("Sync of “A” paused: 5 entries would be deleted at once.", TooManyDeletions("h", "A", 5).message)
        val text = AccountRemovalText.of(AccountAreaStatus.Owner(2), "Trip", "3 entries")!!
        assertEquals("Delete Everywhere", text.confirm)
        assertEquals(
            "“Trip” will be deleted from your account and from this device, including receipts: 3 entries. " +
                "The other members (2) will lose access; what’s already on their devices stays there. This can’t be undone.",
            text.message,
        )
    }
}
