package com.pearsonmedia.seddly.service.billing

import android.app.Activity
import android.content.Context
import com.android.billingclient.api.AcknowledgePurchaseParams
import com.android.billingclient.api.BillingClient
import com.android.billingclient.api.BillingClient.BillingResponseCode
import com.android.billingclient.api.BillingClientStateListener
import com.android.billingclient.api.BillingFlowParams
import com.android.billingclient.api.BillingFlowParams.SubscriptionUpdateParams
import com.android.billingclient.api.BillingResult
import com.android.billingclient.api.PendingPurchasesParams
import com.android.billingclient.api.ProductDetails
import com.android.billingclient.api.Purchase
import com.android.billingclient.api.QueryProductDetailsParams
import com.android.billingclient.api.QueryPurchasesParams
import com.android.billingclient.api.acknowledgePurchase
import com.android.billingclient.api.queryProductDetails
import com.android.billingclient.api.queryPurchasesAsync
import dagger.hilt.android.qualifiers.ApplicationContext
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.channels.BufferOverflow
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import javax.inject.Inject
import javax.inject.Singleton
import kotlin.coroutines.resume

@Singleton
class PlayBillingGateway @Inject constructor(
    @ApplicationContext context: Context
) : BillingGateway {

    private val _updates = MutableSharedFlow<BillingOutcome<List<OwnedPurchase>>>(
        extraBufferCapacity = 8,
        onBufferOverflow = BufferOverflow.DROP_OLDEST
    )
    override val updates: Flow<BillingOutcome<List<OwnedPurchase>>> = _updates

    private val connecting = Mutex()
    private var details: Map<String, ProductDetails> = emptyMap()

    private val client = BillingClient.newBuilder(context)
        .setListener { result, purchases ->
            _updates.tryEmit(
                if (result.responseCode == BillingResponseCode.OK) {
                    BillingOutcome.Success(purchases.orEmpty().map { it.toOwned() })
                } else {
                    result.toFailure()
                }
            )
        }
        .enablePendingPurchases(PendingPurchasesParams.newBuilder().enableOneTimeProducts().build())
        .enableAutoServiceReconnection()
        .build()

    override suspend fun offers(): BillingOutcome<List<PlanOffer>> {
        connect()?.let { return it }
        val params = QueryProductDetailsParams.newBuilder()
            .setProductList(
                Products.ALL.map {
                    QueryProductDetailsParams.Product.newBuilder()
                        .setProductId(it)
                        .setProductType(BillingClient.ProductType.SUBS)
                        .build()
                }
            )
            .build()
        val result = client.queryProductDetails(params)
        if (result.billingResult.responseCode != BillingResponseCode.OK) return result.billingResult.toFailure()
        val found = result.productDetailsList.orEmpty()
        details = found.associateBy { it.productId }
        return BillingOutcome.Success(
            found.mapNotNull { product ->
                val phase = product.basePlan()?.pricingPhases?.pricingPhaseList?.lastOrNull() ?: return@mapNotNull null
                PlanOffer(
                    productId = product.productId,
                    tier = Products.tierOf(product.productId),
                    yearly = Products.isYearly(product.productId),
                    formattedPrice = phase.formattedPrice,
                    priceMicros = phase.priceAmountMicros
                )
            }
        )
    }

    override suspend fun purchases(): BillingOutcome<List<OwnedPurchase>> {
        connect()?.let { return it }
        val result = client.queryPurchasesAsync(
            QueryPurchasesParams.newBuilder().setProductType(BillingClient.ProductType.SUBS).build()
        )
        return if (result.billingResult.responseCode == BillingResponseCode.OK) {
            BillingOutcome.Success(result.purchasesList.map { it.toOwned() })
        } else {
            result.billingResult.toFailure()
        }
    }

    override suspend fun acknowledge(token: String): Boolean {
        if (connect() != null) return false
        return client.acknowledgePurchase(AcknowledgePurchaseParams.newBuilder().setPurchaseToken(token).build())
            .responseCode == BillingResponseCode.OK
    }

    override suspend fun launch(
        activity: Activity,
        offer: PlanOffer,
        accountId: String,
        replacing: Replacement?
    ): BillingOutcome<Unit> {
        connect()?.let { return it }
        val product = details[offer.productId] ?: return BillingOutcome.Failure(BillingFailure.UNAVAILABLE)
        val plan = product.basePlan() ?: return BillingOutcome.Failure(BillingFailure.UNAVAILABLE)
        val params = BillingFlowParams.newBuilder()
            .setProductDetailsParamsList(
                listOf(
                    BillingFlowParams.ProductDetailsParams.newBuilder()
                        .setProductDetails(product)
                        .setOfferToken(plan.offerToken)
                        .build()
                )
            )
            .setObfuscatedAccountId(accountId)
        if (replacing != null) {
            params.setSubscriptionUpdateParams(
                SubscriptionUpdateParams.newBuilder()
                    .setOldPurchaseToken(replacing.oldToken)
                    .setSubscriptionReplacementMode(
                        if (replacing.immediate) SubscriptionUpdateParams.ReplacementMode.WITH_TIME_PRORATION
                        else SubscriptionUpdateParams.ReplacementMode.DEFERRED
                    )
                    .build()
            )
        }
        val result = withContext(Dispatchers.Main) { client.launchBillingFlow(activity, params.build()) }
        return if (result.responseCode == BillingResponseCode.OK) BillingOutcome.Success(Unit) else result.toFailure()
    }

    /** The regular price, not an introductory offer whose terms the paywall does not explain. */
    private fun ProductDetails.basePlan() =
        subscriptionOfferDetails?.firstOrNull { it.offerId == null }

    /** Null when connected. */
    private suspend fun connect(): BillingOutcome.Failure? = connecting.withLock {
        if (client.isReady) return null
        suspendCancellableCoroutine { continuation ->
            client.startConnection(object : BillingClientStateListener {
                override fun onBillingSetupFinished(result: BillingResult) {
                    if (!continuation.isActive) return
                    continuation.resume(if (result.responseCode == BillingResponseCode.OK) null else result.toFailure())
                }

                // Automatic reconnection handles later drops.
                override fun onBillingServiceDisconnected() {
                    if (continuation.isActive) continuation.resume(BillingOutcome.Failure(BillingFailure.UNAVAILABLE))
                }
            })
        }
    }

    private fun Purchase.toOwned() = OwnedPurchase(
        token = purchaseToken,
        productIds = products,
        isPurchased = purchaseState == Purchase.PurchaseState.PURCHASED,
        isAcknowledged = isAcknowledged
    )

    private fun BillingResult.toFailure() = BillingOutcome.Failure(
        when (responseCode) {
            BillingResponseCode.USER_CANCELED -> BillingFailure.CANCELLED
            BillingResponseCode.ITEM_ALREADY_OWNED -> BillingFailure.ALREADY_OWNED
            BillingResponseCode.SERVICE_DISCONNECTED,
            BillingResponseCode.SERVICE_UNAVAILABLE,
            BillingResponseCode.BILLING_UNAVAILABLE,
            BillingResponseCode.NETWORK_ERROR,
            BillingResponseCode.ITEM_UNAVAILABLE -> BillingFailure.UNAVAILABLE
            else -> BillingFailure.OTHER
        }
    )
}
