package com.pearsonmedia.seddly.ui.screens.paywall

import android.app.Activity
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.pearsonmedia.seddly.domain.SubscriptionTier
import com.pearsonmedia.seddly.service.billing.BillingService
import com.pearsonmedia.seddly.service.billing.OffersState
import com.pearsonmedia.seddly.service.billing.PlanOffer
import com.pearsonmedia.seddly.service.billing.PurchaseState
import com.pearsonmedia.seddly.service.billing.RestoreResult
import com.pearsonmedia.seddly.service.billing.VerificationState
import dagger.hilt.android.lifecycle.HiltViewModel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch
import javax.inject.Inject

data class PaywallUiState(
    val offers: OffersState = OffersState.Loading,
    val yearly: Boolean = true,
    val currentTier: SubscriptionTier = SubscriptionTier.FREE,
    val activeProductId: String? = null,
    val purchase: PurchaseState = PurchaseState.Idle,
    val restore: RestoreResult? = null,
    val verification: VerificationState = VerificationState.NotNeeded
) {
    fun offer(tier: SubscriptionTier): PlanOffer? =
        (offers as? OffersState.Ready)?.offers?.firstOrNull { it.tier == tier && it.yearly == yearly }

    /** What a year costs less than twelve months, from live prices. Null unless every plan saves something. */
    val yearlySavingPercent: Int?
        get() {
            val all = (offers as? OffersState.Ready)?.offers ?: return null
            return listOf(SubscriptionTier.PRO, SubscriptionTier.PRO_PLUS).map { tier ->
                val month = all.firstOrNull { it.tier == tier && !it.yearly }?.priceMicros ?: return null
                val year = all.firstOrNull { it.tier == tier && it.yearly }?.priceMicros ?: return null
                if (month <= 0) return null
                (100 - year * 100.0 / (month * 12)).toInt()
            }.min().takeIf { it > 0 }
        }
}

@HiltViewModel
class PaywallViewModel @Inject constructor(private val billing: BillingService) : ViewModel() {

    private data class Local(val yearly: Boolean = true, val restore: RestoreResult? = null)

    private val local = MutableStateFlow(Local())
    private val owned = combine(billing.currentTier, billing.activeProductId, billing.verification, ::Triple)

    val uiState: StateFlow<PaywallUiState> = combine(
        billing.offers, owned, billing.purchaseState, local
    ) { offers, (tier, productId, verification), purchase, local ->
        PaywallUiState(offers, local.yearly, tier, productId, purchase, local.restore, verification)
    }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), PaywallUiState())

    init {
        billing.clearPurchaseState()
        loadOffers()
    }

    fun loadOffers() {
        viewModelScope.launch { billing.loadOffers() }
    }

    fun onPeriodChange(yearly: Boolean) {
        local.value = local.value.copy(yearly = yearly)
    }

    fun buy(activity: Activity, offer: PlanOffer) {
        local.value = local.value.copy(restore = null)
        viewModelScope.launch { billing.buy(activity, offer) }
    }

    fun restore() {
        billing.clearPurchaseState()
        viewModelScope.launch { local.value = local.value.copy(restore = billing.restore()) }
    }
}
