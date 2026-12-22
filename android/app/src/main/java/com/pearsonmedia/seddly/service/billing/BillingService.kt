package com.pearsonmedia.seddly.service.billing

import android.app.Activity
import com.pearsonmedia.seddly.data.remote.ApiResult
import com.pearsonmedia.seddly.data.remote.ServiceFailure
import com.pearsonmedia.seddly.data.remote.SupabaseClient
import com.pearsonmedia.seddly.di.ApplicationScope
import com.pearsonmedia.seddly.domain.SubscriptionTier
import com.pearsonmedia.seddly.domain.TierProvider
import com.pearsonmedia.seddly.service.auth.AuthService
import com.pearsonmedia.seddly.service.auth.SecureStore
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import java.util.concurrent.TimeUnit
import javax.inject.Inject
import javax.inject.Singleton

sealed interface OffersState {
    data object Loading : OffersState
    data class Ready(val offers: List<PlanOffer>) : OffersState
    data object Unavailable : OffersState
}

sealed interface PurchaseState {
    data object Idle : PurchaseState
    data object InProgress : PurchaseState

    /** The payment method needs more time. Google Play finishes it later. */
    data object Pending : PurchaseState

    /** Accepted by Google Play, but the running plan stays until its next renewal. */
    data class Scheduled(val tier: SubscriptionTier) : PurchaseState
    data class Completed(val tier: SubscriptionTier) : PurchaseState
    data class Failed(val reason: BillingFailure) : PurchaseState
}

enum class RestoreResult { RESTORED, NOTHING_TO_RESTORE, FAILED }

/** Whether the server knows about the purchase. AI and sync need it to. */
sealed interface VerificationState {
    data object NotNeeded : VerificationState
    data object InProgress : VerificationState
    data class Verified(val tier: SubscriptionTier) : VerificationState
    data class Failed(val reason: ServiceFailure) : VerificationState
}

/** Schedules another verification attempt for when the network is back. */
fun interface VerificationRetry {
    fun schedule()
}

@Serializable
internal data class VerifyResponse(
    val tier: String,
    val status: String,
    @SerialName("expires_at") val expiresAt: String? = null
) {
    val effectiveTier: SubscriptionTier
        get() = when (status) {
            "active", "grace_period" -> SubscriptionTier.fromValue(tier) ?: throw IllegalArgumentException("Unknown tier $tier")
            "expired", "revoked" -> SubscriptionTier.FREE
            else -> throw IllegalArgumentException("Unknown status $status")
        }
}

/**
 * Subscriptions through Google Play. Play decides what the device has; the
 * server is told so that AI and sync work, and can lower the tier when it
 * knows a purchase was refunded.
 */
@Singleton
class BillingService @Inject constructor(
    private val gateway: BillingGateway,
    private val auth: AuthService,
    private val client: SupabaseClient,
    private val storage: SecureStore,
    private val retry: VerificationRetry,
    @ApplicationScope private val scope: CoroutineScope
) : TierProvider {

    @Serializable
    private data class VerifiedPurchase(val token: String, val userId: String, val tier: String, val at: Long)

    private val mutex = Mutex()
    private var loaded = false
    private var owned: List<OwnedPurchase> = emptyList()
    private var verified: VerifiedPurchase? = null

    /** The lower plan the user is moving to, which starts only when the current one renews. */
    private var plannedTier: SubscriptionTier? = null

    /** False while Google Play still has to be told that a purchase arrived. It refunds one after three days without. */
    var isAcknowledged = true
        private set

    private val _currentTier = MutableStateFlow(SubscriptionTier.FREE)
    override val currentTier: StateFlow<SubscriptionTier> = _currentTier.asStateFlow()

    private val _offers = MutableStateFlow<OffersState>(OffersState.Loading)
    val offers: StateFlow<OffersState> = _offers.asStateFlow()

    private val _purchaseState = MutableStateFlow<PurchaseState>(PurchaseState.Idle)
    val purchaseState: StateFlow<PurchaseState> = _purchaseState.asStateFlow()

    private val _verification = MutableStateFlow<VerificationState>(VerificationState.NotNeeded)
    val verification: StateFlow<VerificationState> = _verification.asStateFlow()

    private val _activeProductId = MutableStateFlow<String?>(null)
    val activeProductId: StateFlow<String?> = _activeProductId.asStateFlow()

    override suspend fun load(): SubscriptionTier = mutex.withLock { loadLocked() }

    /** Call once per process. */
    fun start() {
        scope.launch {
            gateway.updates.collect { outcome ->
                when (outcome) {
                    is BillingOutcome.Success -> onPurchased(outcome.value)
                    is BillingOutcome.Failure -> _purchaseState.value =
                        if (outcome.reason == BillingFailure.CANCELLED) PurchaseState.Idle else PurchaseState.Failed(outcome.reason)
                }
            }
        }
        scope.launch {
            auth.load()
            // A purchase belongs to one identity, so a new one must present it again.
            auth.session.map { it?.userId }.distinctUntilChanged().drop(1).collect { if (it != null) verify() }
        }
    }

    /** Re-reads purchases from Play. Call whenever the app comes to the foreground. */
    suspend fun refresh(): Boolean = when (val result = gateway.purchases()) {
        is BillingOutcome.Failure -> false
        is BillingOutcome.Success -> {
            accept(result.value)
            true
        }
    }

    suspend fun loadOffers() {
        if (_offers.value !is OffersState.Ready) _offers.value = OffersState.Loading
        _offers.value = when (val result = gateway.offers()) {
            is BillingOutcome.Success -> if (result.value.isEmpty()) OffersState.Unavailable else OffersState.Ready(result.value)
            is BillingOutcome.Failure -> OffersState.Unavailable
        }
    }

    suspend fun buy(activity: Activity, offer: PlanOffer) {
        _purchaseState.value = PurchaseState.InProgress
        // The server only accepts purchases that carry its user id, so without
        // one the user would pay for AI and sync that never start working.
        val session = when (val identity = auth.ensureIdentity()) {
            is ApiResult.Success -> identity.value
            is ApiResult.Failure -> {
                _purchaseState.value = PurchaseState.Failed(BillingFailure.SERVER_UNAVAILABLE)
                return
            }
        }
        // Fresh, so an upgrade replaces the plan that is really running. Without
        // an answer it could start a second subscription beside the first.
        if (!refresh()) {
            _purchaseState.value = PurchaseState.Failed(BillingFailure.UNAVAILABLE)
            return
        }
        val current = owned.filter { it.isPurchased }.maxByOrNull { it.tier }
        val replacement = current?.takeIf { offer.productId !in it.productIds }?.let {
            Replacement(oldToken = it.token, immediate = offer.tier >= it.tier)
        }
        plannedTier = offer.tier.takeIf { replacement?.immediate == false }
        val outcome = gateway.launch(activity, offer, session.userId, replacement)
        if (outcome is BillingOutcome.Failure) {
            _purchaseState.value =
                if (outcome.reason == BillingFailure.CANCELLED) PurchaseState.Idle else PurchaseState.Failed(outcome.reason)
        }
    }

    suspend fun restore(): RestoreResult {
        if (!refresh()) return RestoreResult.FAILED
        verify(force = true)
        return if (load() == SubscriptionTier.FREE) RestoreResult.NOTHING_TO_RESTORE else RestoreResult.RESTORED
    }

    fun clearPurchaseState() {
        _purchaseState.value = PurchaseState.Idle
    }

    /** Presents the best purchase to the server. Does nothing, and contacts nobody, without one. */
    suspend fun verify(force: Boolean = false) {
        val best = owned.filter { it.isPurchased }.maxByOrNull { it.tier }
        val productId = best?.productId
        if (best == null || productId == null || best.tier == SubscriptionTier.FREE) {
            _verification.value = VerificationState.NotNeeded
            return
        }
        if (!client.isConfigured) {
            _verification.value = VerificationState.Failed(ServiceFailure.NOT_CONFIGURED)
            return
        }
        val session = when (val identity = auth.ensureIdentity()) {
            is ApiResult.Success -> identity.value
            is ApiResult.Failure -> return verificationFailed(identity.reason)
        }
        val known = mutex.withLock { loadLocked(); verified }
        if (!force && known != null && known.token == best.token && known.userId == session.userId &&
            System.currentTimeMillis() - known.at < known.validFor(best.tier)
        ) {
            _verification.value = VerificationState.Verified(_currentTier.value)
            return
        }

        _verification.value = VerificationState.InProgress
        val body = buildJsonObject {
            put("platform", "google")
            put("product_id", productId)
            put("purchase_token", best.token)
        }.toString()
        val response = auth.authorized(session.userId) { client.send("POST", "functions/v1/verify-purchase", it, body) }
        val tier = when (response) {
            is ApiResult.Failure -> response
            is ApiResult.Success -> SupabaseClient.decode(response.value) { decodeFromString<VerifyResponse>(it).effectiveTier }
        }
        when (tier) {
            is ApiResult.Failure -> verificationFailed(tier.reason)
            is ApiResult.Success -> {
                mutex.withLock {
                    verified = VerifiedPurchase(best.token, session.userId, tier.value.value, System.currentTimeMillis()).also {
                        persist(KEY_VERIFIED, SupabaseClient.json.encodeToString(it))
                    }
                    publishLocked()
                }
                _verification.value = VerificationState.Verified(tier.value)
            }
        }
    }

    private fun verificationFailed(reason: ServiceFailure) {
        _verification.value = VerificationState.Failed(reason)
        if (reason.retriesAutomatically) retry.schedule()
    }

    private suspend fun onPurchased(purchases: List<OwnedPurchase>) {
        // The update holds only the new purchase, so read the full list back.
        if (!refresh()) accept(owned.filterNot { old -> purchases.any { it.token == old.token } } + purchases)
        val planned = plannedTier
        plannedTier = null
        _purchaseState.value = when {
            purchases.isNotEmpty() && purchases.none { it.isPurchased } -> PurchaseState.Pending
            planned != null && load() > planned -> PurchaseState.Scheduled(planned)
            else -> PurchaseState.Completed(load())
        }
    }

    private suspend fun accept(purchases: List<OwnedPurchase>) {
        mutex.withLock {
            loadLocked()
            owned = purchases
            _activeProductId.value = purchases.filter { it.isPurchased }.maxByOrNull { it.tier }?.productId
            publishLocked()
        }
        isAcknowledged = purchases.filter { it.isPurchased && !it.isAcknowledged }.map { gateway.acknowledge(it.token) }.all { it }
        if (!isAcknowledged) retry.schedule()
        scope.launch { verify() }
    }

    private suspend fun publishLocked() {
        val tier = owned.filter { it.isPurchased }.maxOfOrNull { purchase ->
            verified?.takeIf { it.token == purchase.token }?.let { SubscriptionTier.fromValue(it.tier) } ?: purchase.tier
        } ?: SubscriptionTier.FREE
        if (tier != _currentTier.value) persist(KEY_TIER, tier.value)
        _currentTier.value = tier
    }

    private suspend fun loadLocked(): SubscriptionTier {
        if (!loaded) {
            withContext(Dispatchers.IO) {
                verified = storage.getString(KEY_VERIFIED)?.let { raw ->
                    runCatching { SupabaseClient.json.decodeFromString<VerifiedPurchase>(raw) }.getOrNull()
                }
                _currentTier.value = SubscriptionTier.fromValue(storage.getString(KEY_TIER)) ?: SubscriptionTier.FREE
            }
            loaded = true
        }
        return _currentTier.value
    }

    private suspend fun persist(key: String, value: String) = withContext(Dispatchers.IO) { storage.putString(key, value) }

    /** After "Delete All Data": forget what was stored, then ask Play again. */
    suspend fun reset() {
        mutex.withLock {
            verified = null
            owned = emptyList()
            _activeProductId.value = null
            loaded = true
            _currentTier.value = SubscriptionTier.FREE
        }
        refresh()
    }

    /** A lower plan than Google Play reports may be a payment that was fixed since, so it is asked about again soon. */
    private fun VerifiedPurchase.validFor(played: SubscriptionTier): Long =
        if ((SubscriptionTier.fromValue(tier) ?: SubscriptionTier.FREE) < played) RECHECK_LOWERED_MS else REVERIFY_AFTER_MS

    private companion object {
        const val KEY_TIER = "subscription_tier"
        const val KEY_VERIFIED = "verified_purchase"
        val REVERIFY_AFTER_MS = TimeUnit.DAYS.toMillis(1)
        val RECHECK_LOWERED_MS = TimeUnit.MINUTES.toMillis(10)
    }
}
