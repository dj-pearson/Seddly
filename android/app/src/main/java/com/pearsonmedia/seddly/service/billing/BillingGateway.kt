package com.pearsonmedia.seddly.service.billing

import android.app.Activity
import com.pearsonmedia.seddly.domain.SubscriptionTier
import kotlinx.coroutines.flow.Flow

/** One purchasable plan, with Google Play's own price text. */
data class PlanOffer(
    val productId: String,
    val tier: SubscriptionTier,
    val yearly: Boolean,
    val formattedPrice: String,
    val priceMicros: Long
)

data class OwnedPurchase(
    val token: String,
    val productIds: List<String>,
    /** False while a slow payment method is still pending. */
    val isPurchased: Boolean,
    val isAcknowledged: Boolean
) {
    val tier: SubscriptionTier get() = productIds.maxOfOrNull(Products::tierOf) ?: SubscriptionTier.FREE
    val productId: String? get() = productIds.maxByOrNull(Products::tierOf)
}

enum class BillingFailure {
    CANCELLED,
    UNAVAILABLE,
    ALREADY_OWNED,

    /** Our server could not be reached before the purchase, so none was started. */
    SERVER_UNAVAILABLE,
    OTHER
}

sealed interface BillingOutcome<out T> {
    data class Success<T>(val value: T) : BillingOutcome<T>
    data class Failure(val reason: BillingFailure) : BillingOutcome<Nothing>
}

/** Replaces the running subscription so nobody pays for two at once. */
data class Replacement(val oldToken: String, val immediate: Boolean)

/** Google Play Billing reduced to what the app uses, so the rules above it can be tested. */
interface BillingGateway {
    /** Results of purchase flows, including ones finished outside the app. */
    val updates: Flow<BillingOutcome<List<OwnedPurchase>>>

    suspend fun offers(): BillingOutcome<List<PlanOffer>>
    suspend fun purchases(): BillingOutcome<List<OwnedPurchase>>
    suspend fun acknowledge(token: String): Boolean
    suspend fun launch(activity: Activity, offer: PlanOffer, accountId: String, replacing: Replacement?): BillingOutcome<Unit>
}

/** Product ids in Play Console. Play allows lower case only, unlike the App Store ids. */
object Products {
    const val PRO_MONTHLY = "com.pearsonmedia.seddly.pro.monthly"
    const val PRO_YEARLY = "com.pearsonmedia.seddly.pro.yearly"
    const val PRO_PLUS_MONTHLY = "com.pearsonmedia.seddly.proplus.monthly"
    const val PRO_PLUS_YEARLY = "com.pearsonmedia.seddly.proplus.yearly"

    val ALL = listOf(PRO_MONTHLY, PRO_YEARLY, PRO_PLUS_MONTHLY, PRO_PLUS_YEARLY)

    fun tierOf(productId: String): SubscriptionTier = when (productId) {
        PRO_MONTHLY, PRO_YEARLY -> SubscriptionTier.PRO
        PRO_PLUS_MONTHLY, PRO_PLUS_YEARLY -> SubscriptionTier.PRO_PLUS
        else -> SubscriptionTier.FREE
    }

    fun isYearly(productId: String): Boolean = productId == PRO_YEARLY || productId == PRO_PLUS_YEARLY
}
