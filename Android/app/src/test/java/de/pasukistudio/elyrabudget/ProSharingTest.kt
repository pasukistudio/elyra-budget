package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.Table
import de.pasukistudio.elyrabudget.data.contentsOf
import de.pasukistudio.elyrabudget.data.isPermanentArea
import de.pasukistudio.elyrabudget.data.removeHousehold
import de.pasukistudio.elyrabudget.data.TransactionType
import de.pasukistudio.elyrabudget.pro.OfferInfo
import de.pasukistudio.elyrabudget.pro.PricePhase
import de.pasukistudio.elyrabudget.pro.ProEntitlement
import de.pasukistudio.elyrabudget.pro.ProMoments
import de.pasukistudio.elyrabudget.pro.ProOffers
import de.pasukistudio.elyrabudget.pro.ProPlan
import de.pasukistudio.elyrabudget.pro.PurchaseInfo
import de.pasukistudio.elyrabudget.pro.PurchaseStatus
import de.pasukistudio.elyrabudget.pro.SharingAccess
import de.pasukistudio.elyrabudget.sync.AccountAreaStatus
import de.pasukistudio.elyrabudget.sync.AccountRemovalText
import de.pasukistudio.elyrabudget.sync.AreaMember
import de.pasukistudio.elyrabudget.sync.AreaMembersMapping
import de.pasukistudio.elyrabudget.sync.SharingText
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.math.BigDecimal
import java.time.LocalDate

class ProSharingTest {
    private fun purchase(product: String, status: PurchaseStatus = PurchaseStatus.PURCHASED, acknowledged: Boolean = true) =
        PurchaseInfo(listOf(product), status, acknowledged, "token-$product")

    // MARK: - Pro

    @Test
    fun activePurchasesGrantPro() {
        for (plan in ProPlan.entries) assertTrue(ProEntitlement.grantsPro(purchase(plan.productId)))
    }

    @Test
    fun pendingAndForeignPurchasesDoNot() {
        assertFalse(ProEntitlement.grantsPro(purchase(ProPlan.YEARLY.productId, PurchaseStatus.PENDING)))
        assertFalse(ProEntitlement.grantsPro(purchase(ProPlan.YEARLY.productId, PurchaseStatus.UNKNOWN)))
        assertFalse(ProEntitlement.grantsPro(purchase("de.pasukistudio.elyrabudget.other")))
    }

    @Test
    fun entitlementIsRecomputedFromAllPurchases() {
        val yearly = purchase(ProPlan.YEARLY.productId)
        val lifetime = purchase(ProPlan.LIFETIME.productId)
        // Ein abgelaufenes Abo fehlt in der Liste, der Lifetime-Kauf hält Pro.
        assertTrue(ProEntitlement.decide(emptyList(), listOf(lifetime), previous = false))
        assertTrue(ProEntitlement.decide(listOf(yearly), emptyList(), previous = false))
        assertFalse(ProEntitlement.decide(emptyList(), emptyList(), previous = true))
    }

    @Test
    fun aFailedQueryKeepsTheLastKnownState() {
        assertTrue(ProEntitlement.decide(null, emptyList(), previous = true))
        assertFalse(ProEntitlement.decide(emptyList(), null, previous = false))
        // Was eine erfolgreiche Abfrage zeigt, zählt trotzdem.
        assertTrue(ProEntitlement.decide(null, listOf(purchase(ProPlan.LIFETIME.productId)), previous = false))
    }

    @Test
    fun onlyPaidUnacknowledgedPurchasesAreAcknowledged() {
        val open = purchase(ProPlan.MONTHLY.productId, acknowledged = false)
        val done = purchase(ProPlan.YEARLY.productId)
        val pending = purchase(ProPlan.LIFETIME.productId, PurchaseStatus.PENDING, acknowledged = false)
        assertEquals(listOf(open), ProEntitlement.toAcknowledge(listOf(open, done, pending)))
    }

    @Test
    fun periodsAndTrials() {
        assertEquals(14, ProOffers.periodDays("P14D"))
        assertEquals(14, ProOffers.periodDays("P2W"))
        assertEquals(30, ProOffers.periodDays("P1M"))
        assertEquals(365, ProOffers.periodDays("P1Y"))
        assertEquals(0, ProOffers.periodDays("kaputt"))

        val trial = OfferInfo("trial", listOf(PricePhase(0, "Gratis", "P14D", 1), PricePhase(24_990_000, "24,99 €", "P1Y", 0)))
        val base = OfferInfo("base", listOf(PricePhase(24_990_000, "24,99 €", "P1Y", 0)))
        assertEquals(14, ProOffers.trialDays(trial))
        assertNull(ProOffers.trialDays(base))
        assertEquals("24,99 €", ProOffers.recurringPrice(trial))
        assertEquals(trial, ProOffers.pick(listOf(base, trial)))
        assertEquals(base, ProOffers.pick(listOf(base)))
        assertNull(ProOffers.pick(emptyList()))
    }

    @Test
    fun monthReviewOnlyInTheFirstWeekOncePerMonth() {
        assertEquals("2026-12", ProMoments.monthReviewKey(LocalDate.of(2026, 12, 3), "", false))
        assertNull(ProMoments.monthReviewKey(LocalDate.of(2026, 12, 8), "", false))
        assertNull(ProMoments.monthReviewKey(LocalDate.of(2026, 12, 3), "2026-12", false))
        assertNull(ProMoments.monthReviewKey(LocalDate.of(2026, 12, 3), "", true))
    }

    @Test
    fun monthReviewStaysHiddenWithoutLastMonthData() {
        assertNull(ProMoments.monthReviewKey(LocalDate.of(2026, 12, 3), "", false, previousMonthHasData = false))
        assertEquals("2026-12", ProMoments.monthReviewKey(LocalDate.of(2026, 12, 3), "", false, previousMonthHasData = true))
    }

    @Test
    fun sharingGraceLastsSevenDays() {
        val day = 86_400_000L
        val now = 100 * day
        assertEquals(SharingAccess.Paused, SharingAccess.state(null, now))
        assertEquals(SharingAccess.Active, SharingAccess.state(now + 1, now))
        assertEquals(SharingAccess.Active, SharingAccess.state(Long.MAX_VALUE, now))
        assertEquals(SharingAccess.Grace(7), SharingAccess.state(now - 1, now))
        assertEquals(SharingAccess.Grace(1), SharingAccess.state(now - 6 * day - 1, now))
        assertEquals(SharingAccess.Paused, SharingAccess.state(now - 7 * day, now))
    }

    // MARK: - Teilen

    private fun member(name: String, owner: Boolean, me: Boolean) = AreaMember("id-$name", name, owner, me, null)

    @Test
    fun statusFollowsTheMembers() {
        assertEquals(AccountAreaStatus.NotInAccount, AccountAreaStatus.of(emptyList()))
        assertEquals(AccountAreaStatus.NotInAccount, AccountAreaStatus.of(listOf(member("a", true, false))))
        assertEquals(AccountAreaStatus.Owner(0), AccountAreaStatus.of(listOf(member("a", true, true))))
        assertEquals(
            AccountAreaStatus.Owner(2),
            AccountAreaStatus.of(listOf(member("a", true, true), member("b", false, false), member("c", false, false))),
        )
        assertEquals(AccountAreaStatus.Member, AccountAreaStatus.of(listOf(member("a", true, false), member("b", false, true))))
    }

    @Test
    fun membersAreMappedWithNamesAndRoles() {
        val rows = listOf(
            mapOf("user_id" to JsonPrimitive("u1"), "role" to JsonPrimitive("owner"), "created_at" to JsonPrimitive("2026-12-01T10:00:00.123456+00:00")),
            mapOf("user_id" to JsonPrimitive("U2"), "role" to JsonPrimitive("member"), "created_at" to JsonPrimitive("2026-12-02T10:00:00Z")),
        )
        val profiles = listOf(
            mapOf("id" to JsonPrimitive("u1"), "display_name" to JsonPrimitive("Anna")),
            mapOf("id" to JsonPrimitive("u2"), "display_name" to JsonPrimitive("")),
        )
        val members = AreaMembersMapping.members(rows, profiles, me = "U1")
        assertEquals(listOf("Anna (du)", "Ohne Namen"), members.map { it.title })
        assertEquals(listOf(true, false), members.map { it.isOwner })
        assertEquals(listOf(true, false), members.map { it.isMe })
        assertEquals(java.time.Instant.parse("2026-12-01T10:00:00.123456Z"), members[0].joined)
        assertEquals(java.time.Instant.parse("2026-12-02T10:00:00Z"), members[1].joined)
    }

    @Test
    fun removalTextsDependOnTheStatus() {
        val contents = "3 Buchungen, 1 Budgets, 0 Fixkosten, 0 Sparziele"
        assertNull(AccountRemovalText.of(AccountAreaStatus.Checking, "Reise", contents))
        assertNull(AccountRemovalText.of(AccountAreaStatus.Member, "Reise", contents))
        val owner = AccountRemovalText.of(AccountAreaStatus.Owner(2), "Reise", contents)!!
        assertEquals("Bereich überall löschen", owner.button)
        assertTrue(owner.message.contains("Die anderen Mitglieder (2) verlieren den Zugang"))
        assertFalse(AccountRemovalText.of(AccountAreaStatus.Owner(0), "Reise", contents)!!.message.contains("verlieren"))
        assertEquals("Bereich löschen", AccountRemovalText.of(AccountAreaStatus.NotInAccount, "Reise", contents)!!.button)
        assertEquals("Von diesem Gerät löschen", AccountRemovalText.of(AccountAreaStatus.Unknown, "Reise", contents)!!.button)
        val signedOut = AccountRemovalText.of(AccountAreaStatus.SignedOut, "Reise", contents)!!
        assertEquals("Bereich löschen", signedOut.button)
        assertFalse(signedOut.message.contains("Konto"))
    }

    @Test
    fun databaseMessagesBecomeGerman() {
        assertEquals("Einladen kann nur, wer den Bereich verwaltet.", SharingText.problem("new row violates row-level security policy"))
        assertEquals("Der Code stimmt nicht oder ist abgelaufen. Lass dir einen neuen geben.", SharingText.problem("invitation invalid or expired"))
        assertEquals("anderes", SharingText.problem("anderes"))
    }

    // MARK: - Lokal entfernen

    @Test
    fun leavingRemovesTheAreaAndItsRowsOnly() = runTest {
        val server = FakeServer()
        val device = Device(server, "anna")
        device.repo.ensureDefaultHousehold()
        val personal = device.repo.snapshot().households.single()
        val shared = device.repo.saveHousehold(null, "Reise", "person.2.fill", "#1D5C43", BigDecimal.ZERO)
        device.repo.saveTransaction(null, shared, null, "Hotel", BigDecimal("80"), LocalDate.of(2026, 12, 1), "", TransactionType.EXPENSE)
        device.repo.saveTransaction(null, personal.id, null, "Brot", BigDecimal("3"), LocalDate.of(2026, 12, 1), "", TransactionType.EXPENSE)
        device.sync()

        assertEquals(1, device.repo.contentsOf(shared).transactions)
        device.repo.removeHousehold(shared)
        device.state.households.remove(shared)

        assertEquals(listOf(personal.id), device.repo.snapshot().households.map { it.id })
        assertEquals(listOf("Brot"), device.repo.snapshot().transactions.map { it.title })
        assertEquals(0, device.store.all(Table.TRANSACTIONS, shared).size)
        // Ohne Gedächtnis zählt das Entfernen nicht als Löschen auf dem Server.
        assertEquals(0, device.sync().deletedRemotely)
    }

    @Test
    fun personalAreaStaysPermanent() {
        val personal = de.pasukistudio.elyrabudget.data.Household("p", "Persönlich", "person.fill", "#000000", 0, false, BigDecimal.ZERO, 70, 100)
        val other = personal.copy(id = "o", name = "Reise")
        assertTrue(isPermanentArea(personal, listOf(personal, other)))
        assertFalse(isPermanentArea(other, listOf(personal, other)))
        // Ein überzähliger zweiter darf weg.
        assertFalse(isPermanentArea(personal, listOf(personal, personal.copy(id = "p2"))))
    }

    // MARK: - Abgleich

    @Test
    fun detachedAreaIsNotSyncedUntilBackInTheAccount() = runTest {
        val server = FakeServer()
        val device = Device(server, "anna")
        device.repo.ensureDefaultHousehold()
        val id = device.repo.snapshot().households.single().id
        device.sync()
        // Das Konto verliert den Bereich.
        server.members.remove(id)
        assertEquals(listOf(id), device.sync().lostAreas.map { it.id })

        device.state.households.getValue(id).detached = true
        device.repo.saveHousehold(device.repo.snapshot().households.single(), "Persönlich", "person.fill", "#123456", BigDecimal.ZERO)
        val quiet = device.sync()
        assertTrue(quiet.lostAreas.isEmpty())
        assertEquals(0, quiet.uploaded)
    }
}
