package de.pasukistudio.elyrabudget.pro

import android.app.Activity
import android.content.Context
import com.android.billingclient.api.AcknowledgePurchaseParams
import com.android.billingclient.api.BillingClient
import com.android.billingclient.api.BillingClientStateListener
import com.android.billingclient.api.BillingFlowParams
import com.android.billingclient.api.BillingResult
import com.android.billingclient.api.PendingPurchasesParams
import com.android.billingclient.api.ProductDetails
import com.android.billingclient.api.Purchase
import com.android.billingclient.api.PurchasesUpdatedListener
import com.android.billingclient.api.QueryProductDetailsParams
import com.android.billingclient.api.QueryPurchasesParams
import com.android.billingclient.api.acknowledgePurchase
import com.android.billingclient.api.queryProductDetails
import com.android.billingclient.api.queryPurchasesAsync
import de.pasukistudio.elyrabudget.BuildConfig
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/** Ein Pro-Angebot, wie es die Kaufseite zeigt. */
data class ProProduct(
    val plan: ProPlan,
    val price: String,
    /** Tage der kostenlosen Testphase, nur wenn dieses Konto sie noch nutzen darf. */
    val trialDays: Int?,
    internal val details: ProductDetails,
    internal val offerToken: String?,
)

data class BillingState(
    val products: Map<ProPlan, ProProduct> = emptyMap(),
    val selected: ProPlan = ProPlan.YEARLY,
    val isLoading: Boolean = false,
    val isRestoring: Boolean = false,
    /** Falsch, wenn dieses Gerät keine Käufe zulässt, etwa ohne Play Store. */
    val available: Boolean = true,
    val error: String? = null,
    /** Warum die Angebote nicht geladen werden konnten; die Seite zeigt es mit "Erneut versuchen". */
    val loadError: String? = null,
    /** Was das Wiederherstellen fand, bis es bestätigt wird. */
    val restoreMessage: String? = null,
) {
    val selectedProduct: ProProduct? get() = products[selected]
    val offerState: ProOfferState get() = ProOffer.state(isLoading, selectedProduct != null, loadError)
}

/**
 * Pro über Google Play, wie `ProAccessManager` in der iOS-App: Produkte laden,
 * kaufen, Käufe wiederherstellen, Käufe bestätigen und den Stand aus allen
 * Käufen neu berechnen. Der Stand landet in `isPro`.
 */
class ProBilling(
    context: Context,
    private val scope: CoroutineScope,
    private val isPro: MutableStateFlow<Boolean>,
) {
    private val prefs = context.applicationContext.getSharedPreferences("pro", Context.MODE_PRIVATE)
    private val connectLock = Mutex()
    private val _state = MutableStateFlow(BillingState())
    val state: StateFlow<BillingState> = _state

    /** Aus den Käufen berechnet; beim Start der zuletzt bekannte Stand, damit nichts flackert. */
    private var entitled = prefs.getBoolean(KEY_ENTITLED, false)

    private val _debugPro = MutableStateFlow(BuildConfig.DEBUG && prefs.getBoolean(KEY_DEBUG, false))

    /** Nur in Debug-Builds: Pro zum Testen, ohne Kauf. */
    val debugPro: StateFlow<Boolean> = _debugPro

    private val client: BillingClient = BillingClient.newBuilder(context.applicationContext)
        .setListener(PurchasesUpdatedListener { result, purchases -> scope.launch { onPurchasesUpdated(result, purchases) } })
        .enablePendingPurchases(PendingPurchasesParams.newBuilder().enableOneTimeProducts().build())
        .enableAutoServiceReconnection()
        .build()

    init {
        publish()
    }

    private fun publish() {
        isPro.value = entitled || (BuildConfig.DEBUG && _debugPro.value)
    }

    fun setDebugPro(enabled: Boolean) {
        if (!BuildConfig.DEBUG) return
        _debugPro.value = enabled
        prefs.edit().putBoolean(KEY_DEBUG, enabled).apply()
        publish()
    }

    fun select(plan: ProPlan) = _state.update { it.copy(selected = plan) }

    fun clearError() = _state.update { it.copy(error = null) }

    fun clearRestoreMessage() = _state.update { it.copy(restoreMessage = null) }

    private fun fail(message: String) = _state.update { it.copy(error = message) }

    // MARK: - Verbindung

    /** Verbindet mit Google Play. Gibt zurück, ob Käufe auf diesem Gerät möglich sind. */
    private suspend fun connect(): Boolean = connectLock.withLock {
        if (client.isReady) return true
        val done = CompletableDeferred<Boolean>()
        try {
            client.startConnection(object : BillingClientStateListener {
                override fun onBillingSetupFinished(result: BillingResult) {
                    done.complete(result.responseCode == BillingClient.BillingResponseCode.OK)
                }

                override fun onBillingServiceDisconnected() = Unit
            })
        } catch (error: RuntimeException) {
            done.complete(false)
        }
        val ok = done.await()
        _state.update { it.copy(available = ok) }
        ok
    }

    /** Beim Start der App und bei der Rückkehr in sie. */
    fun start() {
        scope.launch { refreshEntitlement() }
    }

    // MARK: - Produkte

    suspend fun loadProducts() {
        val current = _state.value
        if (current.products.size >= ProPlan.entries.size || current.isLoading) return
        _state.update { it.copy(isLoading = true, loadError = null) }
        try {
            if (!connect()) {
                _state.update { it.copy(loadError = ProOffer.DEVICE_UNAVAILABLE) }
                return
            }
            val subscriptions = query(BillingClient.ProductType.SUBS, ProPlan.entries.filter { it.isSubscription })
            val oneTime = query(BillingClient.ProductType.INAPP, ProPlan.entries.filter { !it.isSubscription })
            val loaded = buildMap {
                for (details in subscriptions.orEmpty()) {
                    val plan = ProPlan.of(details.productId) ?: continue
                    val offers = details.subscriptionOfferDetails.orEmpty().map { offer ->
                        offer.offerToken to OfferInfo(
                            offer.offerToken,
                            offer.pricingPhases.pricingPhaseList.map {
                                PricePhase(it.priceAmountMicros, it.formattedPrice, it.billingPeriod, it.billingCycleCount)
                            },
                        )
                    }
                    val picked = ProOffers.pick(offers.map { it.second }) ?: continue
                    put(plan, ProProduct(plan, ProOffers.recurringPrice(picked), ProOffers.trialDays(picked), details, picked.token))
                }
                for (details in oneTime.orEmpty()) {
                    val plan = ProPlan.of(details.productId) ?: continue
                    val price = details.oneTimePurchaseOfferDetails?.formattedPrice ?: continue
                    put(plan, ProProduct(plan, price, null, details, null))
                }
            }
            _state.update { state ->
                val selected = if (loaded.containsKey(state.selected)) state.selected
                else ProPlan.entries.firstOrNull { loaded.containsKey(it) } ?: state.selected
                state.copy(products = loaded, selected = selected)
            }
            if (loaded.isEmpty()) _state.update { it.copy(loadError = ProOffer.UNAVAILABLE_MESSAGE) }
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            _state.update { it.copy(loadError = ProOffer.UNAVAILABLE_MESSAGE) }
        } finally {
            _state.update { it.copy(isLoading = false) }
        }
    }

    private suspend fun query(type: String, plans: List<ProPlan>): List<ProductDetails>? {
        val products = plans.map {
            QueryProductDetailsParams.Product.newBuilder().setProductId(it.productId).setProductType(type).build()
        }
        val result = client.queryProductDetails(QueryProductDetailsParams.newBuilder().setProductList(products).build())
        if (result.billingResult.responseCode != BillingClient.BillingResponseCode.OK) return null
        return result.productDetailsList.orEmpty()
    }

    // MARK: - Stand

    /** Rechnet den Stand aus allen Käufen neu, statt einen alten Wert zu behalten. */
    suspend fun refreshEntitlement() {
        if (!connect()) return
        val subscriptions = purchases(BillingClient.ProductType.SUBS)
        val oneTime = purchases(BillingClient.ProductType.INAPP)
        apply(subscriptions, oneTime)
    }

    private suspend fun purchases(type: String): List<Purchase>? = try {
        val result = client.queryPurchasesAsync(QueryPurchasesParams.newBuilder().setProductType(type).build())
        if (result.billingResult.responseCode == BillingClient.BillingResponseCode.OK) result.purchasesList else null
    } catch (error: CancellationException) {
        throw error
    } catch (error: Exception) {
        null
    }

    private suspend fun apply(subscriptions: List<Purchase>?, oneTime: List<Purchase>?) {
        val decided = ProEntitlement.decide(subscriptions?.map(::info), oneTime?.map(::info), entitled)
        entitled = decided
        prefs.edit().putBoolean(KEY_ENTITLED, decided).apply()
        publish()
        for (purchase in subscriptions.orEmpty() + oneTime.orEmpty()) acknowledgeIfNeeded(purchase)
    }

    private suspend fun acknowledgeIfNeeded(purchase: Purchase) {
        if (ProEntitlement.toAcknowledge(listOf(info(purchase))).isEmpty()) return
        try {
            client.acknowledgePurchase(AcknowledgePurchaseParams.newBuilder().setPurchaseToken(purchase.purchaseToken).build())
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            // Beim nächsten Abgleich erneut; Pro gilt trotzdem schon.
        }
    }

    private fun info(purchase: Purchase) = PurchaseInfo(
        products = purchase.products,
        status = when (purchase.purchaseState) {
            Purchase.PurchaseState.PURCHASED -> PurchaseStatus.PURCHASED
            Purchase.PurchaseState.PENDING -> PurchaseStatus.PENDING
            else -> PurchaseStatus.UNKNOWN
        },
        acknowledged = purchase.isAcknowledged,
        token = purchase.purchaseToken,
    )

    // MARK: - Kaufen

    /** Startet den Kauf des gewählten Modells; das Ergebnis kommt über den Listener. */
    fun purchase(activity: Activity, plan: ProPlan = _state.value.selected) {
        val product = _state.value.products[plan]
        if (product == null) {
            fail(ProOffer.UNAVAILABLE_MESSAGE)
            return
        }
        scope.launch {
            if (!connect()) return@launch
            val details = BillingFlowParams.ProductDetailsParams.newBuilder().setProductDetails(product.details)
                .apply { product.offerToken?.let { setOfferToken(it) } }.build()
            val result = client.launchBillingFlow(
                activity, BillingFlowParams.newBuilder().setProductDetailsParamsList(listOf(details)).build(),
            )
            if (result.responseCode != BillingClient.BillingResponseCode.OK) failure(result)
        }
    }

    private suspend fun onPurchasesUpdated(result: BillingResult, purchases: List<Purchase>?) {
        when (result.responseCode) {
            BillingClient.BillingResponseCode.OK -> {
                val list = purchases.orEmpty()
                if (list.any { it.purchaseState == Purchase.PurchaseState.PENDING }) {
                    fail(Texts.s(R.string.pro_purchase_pending))
                }
                // Neu rechnen: Ein Kauf zählt erst, wenn er bezahlt ist.
                refreshEntitlement()
                if (list.any { ProEntitlement.grantsPro(info(it)) } && !entitled) {
                    entitled = true
                    publish()
                }
            }
            BillingClient.BillingResponseCode.USER_CANCELED -> Unit
            BillingClient.BillingResponseCode.ITEM_ALREADY_OWNED -> refreshEntitlement()
            else -> failure(result)
        }
    }

    private fun failure(result: BillingResult) {
        when (result.responseCode) {
            BillingClient.BillingResponseCode.USER_CANCELED -> Unit
            BillingClient.BillingResponseCode.BILLING_UNAVAILABLE,
            BillingClient.BillingResponseCode.FEATURE_NOT_SUPPORTED,
            BillingClient.BillingResponseCode.SERVICE_UNAVAILABLE,
            -> fail(UNAVAILABLE)
            else -> fail(Texts.s(R.string.pro_purchase_failed))
        }
    }

    // MARK: - Wiederherstellen

    private fun say(message: String) = _state.update { it.copy(restoreMessage = message) }

    /** Google Play kennt die Käufe des Kontos; eine neue Abfrage stellt sie wieder her. */
    suspend fun restorePurchases() {
        if (_state.value.isRestoring) return
        _state.update { it.copy(isRestoring = true) }
        try {
            if (!connect()) {
                say(ProOffer.restoreMessage(entitled, ProOffer.DEVICE_UNAVAILABLE))
                return
            }
            val subscriptions = purchases(BillingClient.ProductType.SUBS)
            val oneTime = purchases(BillingClient.ProductType.INAPP)
            apply(subscriptions, oneTime)
            val failure = ProOffer.RESTORE_FAILED.takeIf { subscriptions == null || oneTime == null }
            say(ProOffer.restoreMessage(entitled, failure.takeUnless { entitled }))
        } finally {
            _state.update { it.copy(isRestoring = false) }
        }
    }

    companion object {
        val UNAVAILABLE: String get() = ProOffer.DEVICE_UNAVAILABLE
        private const val KEY_ENTITLED = "entitled"
        private const val KEY_DEBUG = "debug_pro"
    }
}
