package de.pasukistudio.elyrabudget.pro

import androidx.annotation.StringRes
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import java.time.LocalDate

/** Die drei Pro-Modelle, wie `ProProductPlan` in der iOS-App. */
enum class ProPlan(
    val productId: String,
    @StringRes private val titleRes: Int,
    @StringRes private val subtitleRes: Int,
    val isSubscription: Boolean,
) {
    MONTHLY("de.pasukistudio.elyrabudget.pro.monthly", R.string.pro_plan_monthly, R.string.pro_plan_monthly_detail, true),
    YEARLY("de.pasukistudio.elyrabudget.pro.yearly", R.string.pro_plan_yearly, R.string.pro_plan_yearly_detail, true),
    LIFETIME("de.pasukistudio.elyrabudget.pro.lifetime.v1", R.string.pro_plan_lifetime, R.string.pro_plan_lifetime_detail, false),
    ;

    val title: String get() = Texts.s(titleRes)
    val subtitle: String get() = Texts.s(subtitleRes)

    companion object {
        val productIds: Set<String> = entries.map { it.productId }.toSet()
        fun of(productId: String): ProPlan? = entries.firstOrNull { it.productId == productId }
    }
}

enum class PurchaseStatus { PURCHASED, PENDING, UNKNOWN }

/** Was die Entscheidung von einem Kauf braucht, unabhängig von der Play-Bibliothek. */
data class PurchaseInfo(
    val products: List<String>,
    val status: PurchaseStatus,
    val acknowledged: Boolean,
    val token: String,
)

object ProEntitlement {
    /** Ein bezahlter Kauf eines Pro-Produkts schaltet frei; ein offener Kauf nicht. */
    fun grantsPro(purchase: PurchaseInfo): Boolean =
        purchase.status == PurchaseStatus.PURCHASED && purchase.products.any { it in ProPlan.productIds }

    /**
     * Neuer Stand aus den Käufen der Abos und der einmaligen Käufe. `null` heißt:
     * die Abfrage ist fehlgeschlagen. Dann bleibt der bisherige Stand, damit ein
     * Netzfehler Pro nicht wegnimmt (und Pro auch nicht erfindet).
     */
    fun decide(subscriptions: List<PurchaseInfo>?, oneTime: List<PurchaseInfo>?, previous: Boolean): Boolean {
        val granted = (subscriptions.orEmpty() + oneTime.orEmpty()).any(::grantsPro)
        if (granted) return true
        if (subscriptions != null && oneTime != null) return false
        return previous
    }

    /** Käufe, die Google noch nicht bestätigt bekam; sonst erstattet Google sie nach drei Tagen. */
    fun toAcknowledge(purchases: List<PurchaseInfo>): List<PurchaseInfo> =
        purchases.filter { grantsPro(it) && !it.acknowledged }
}

/** Eine Preisphase eines Abo-Angebots. */
data class PricePhase(
    val priceMicros: Long,
    val formattedPrice: String,
    /** ISO-8601, etwa "P1Y" oder "P2W". */
    val period: String,
    val cycles: Int,
)

data class OfferInfo(val token: String, val phases: List<PricePhase>)

object ProOffers {
    /** Tage einer ISO-8601-Dauer; Monate zählen 30, Jahre 365 Tage wie in der iOS-App. */
    fun periodDays(iso: String): Int {
        val match = Regex("^P(?:(\\d+)Y)?(?:(\\d+)M)?(?:(\\d+)W)?(?:(\\d+)D)?$").matchEntire(iso) ?: return 0
        fun part(index: Int) = match.groupValues[index].toIntOrNull() ?: 0
        return part(1) * 365 + part(2) * 30 + part(3) * 7 + part(4)
    }

    /** Dauer der kostenlosen Testphase, falls das Angebot eine hat. */
    fun trialDays(offer: OfferInfo): Int? {
        val first = offer.phases.firstOrNull() ?: return null
        if (offer.phases.size < 2 || first.priceMicros != 0L) return null
        return (periodDays(first.period) * first.cycles.coerceAtLeast(1)).takeIf { it > 0 }
    }

    /** Das Angebot mit Testphase (Play zeigt es nur, wenn das Konto noch darf), sonst das Basis-Angebot. */
    fun pick(offers: List<OfferInfo>): OfferInfo? =
        offers.firstOrNull { trialDays(it) != null }
            ?: offers.firstOrNull { it.phases.size == 1 }
            ?: offers.firstOrNull()

    /** Der laufende Preis nach einer möglichen Testphase. */
    fun recurringPrice(offer: OfferInfo): String = offer.phases.lastOrNull()?.formattedPrice.orEmpty()
}

/** Wann Pro erwähnt wird; nie beim Start, nie als Pop-up. Wie `ProMoments` in der iOS-App. */
object ProMoments {
    /**
     * Der Vormonat ist in der ersten Woche eines neuen Monats einen Blick wert.
     * Gibt den Schlüssel einmal je Monat zurück, bis er verworfen wird.
     * Ohne Buchungen im Vormonat gibt es nichts zu sehen, dann bleibt der Hinweis weg.
     */
    fun monthReviewKey(date: LocalDate, dismissed: String, hasPro: Boolean, previousMonthHasData: Boolean = true): String? {
        if (hasPro || date.dayOfMonth > 7 || !previousMonthHasData) return null
        val key = "${date.year}-${date.monthValue}"
        return if (key == dismissed) null else key
    }
}

/**
 * Ob ein geteilter Bereich weiter abgeglichen wird: Ein Mitglied mit Pro genügt,
 * danach sieben Tage Kulanz. Der Server muss das Datum liefern; bis er Käufe prüft,
 * wird die Regel nicht angewandt.
 */
sealed interface SharingAccess {
    data object Active : SharingAccess
    data class Grace(val daysLeft: Int) : SharingAccess
    data object Paused : SharingAccess

    companion object {
        const val GRACE_DAYS = 7
        private const val DAY_MILLIS = 86_400_000L

        /** `proUntil`: spätestes Ende von Pro unter den Mitgliedern in ms; null heißt nie; Lifetime ist `Long.MAX_VALUE`. */
        fun state(proUntil: Long?, now: Long): SharingAccess {
            if (proUntil == null) return Paused
            if (proUntil >= now) return Active
            val end = proUntil + GRACE_DAYS * DAY_MILLIS
            if (end <= now) return Paused
            return Grace(Math.ceil((end - now).toDouble() / DAY_MILLIS).toInt())
        }
    }
}

/** Was die Kaufseite für das gewählte Modell anbieten kann, wie `ProOfferState` in der iOS-App. */
sealed interface ProOfferState {
    data object Loading : ProOfferState
    data object Available : ProOfferState
    data class Failed(val message: String) : ProOfferState
}

/** Zustand und Texte der Kaufseite, ohne Play-Bibliothek. */
object ProOffer {
    val UNAVAILABLE_MESSAGE: String get() = Texts.s(R.string.pro_offer_unavailable)
    val DEVICE_UNAVAILABLE: String get() = Texts.s(R.string.pro_device_unavailable)
    val RESTORE_FAILED: String get() = Texts.s(R.string.pro_restore_failed)

    /** Gekauft werden darf nur, wenn ein Produkt geladen ist; sonst Meldung mit "Erneut versuchen". */
    fun state(isLoading: Boolean, hasSelectedProduct: Boolean, loadError: String?): ProOfferState = when {
        hasSelectedProduct -> ProOfferState.Available
        isLoading -> ProOfferState.Loading
        else -> ProOfferState.Failed(loadError ?: UNAVAILABLE_MESSAGE)
    }

    /** Rückmeldung nach "Käufe wiederherstellen": gefunden, nichts gefunden oder Fehler. */
    fun restoreMessage(hasPro: Boolean, failure: String?): String = when {
        hasPro -> Texts.s(R.string.pro_restore_unlocked)
        failure != null -> Texts.s(R.string.pro_restore_error, failure)
        else -> Texts.s(R.string.pro_restore_none)
    }
}
