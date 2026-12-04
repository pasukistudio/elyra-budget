package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.pro.ProOffer
import de.pasukistudio.elyrabudget.pro.ProOfferState
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class ProOfferTest {
    @Test fun purchaseOnlyWithLoadedProduct() {
        assertEquals(ProOfferState.Available, ProOffer.state(isLoading = false, hasSelectedProduct = true, loadError = null))
        assertEquals(ProOfferState.Available, ProOffer.state(isLoading = true, hasSelectedProduct = true, loadError = "x"))
    }

    @Test fun loadingShowsSpinnerOnlyWhileLoading() {
        assertEquals(ProOfferState.Loading, ProOffer.state(isLoading = true, hasSelectedProduct = false, loadError = null))
    }

    @Test fun noProductAndNotLoadingIsFailureWithMessage() {
        assertEquals(
            ProOfferState.Failed(ProOffer.UNAVAILABLE_MESSAGE),
            ProOffer.state(isLoading = false, hasSelectedProduct = false, loadError = null),
        )
        assertEquals(
            ProOfferState.Failed("Kein Play Store"),
            ProOffer.state(isLoading = false, hasSelectedProduct = false, loadError = "Kein Play Store"),
        )
    }

    @Test fun restoreMessages() {
        assertEquals("Pro ist freigeschaltet.", ProOffer.restoreMessage(hasPro = true, failure = null))
        assertEquals("Pro ist freigeschaltet.", ProOffer.restoreMessage(hasPro = true, failure = "x"))
        assertTrue(ProOffer.restoreMessage(hasPro = false, failure = null).contains("kein Kauf"))
        assertEquals(
            "Deine Käufe konnten nicht wiederhergestellt werden. Fehler",
            ProOffer.restoreMessage(hasPro = false, failure = "Fehler"),
        )
    }
}
