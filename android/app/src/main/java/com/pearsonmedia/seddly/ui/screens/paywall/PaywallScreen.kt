package com.pearsonmedia.seddly.ui.screens.paywall

import androidx.activity.compose.LocalActivity
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.pearsonmedia.seddly.R
import com.pearsonmedia.seddly.domain.SubscriptionTier
import com.pearsonmedia.seddly.service.billing.BillingFailure
import com.pearsonmedia.seddly.service.billing.OffersState
import com.pearsonmedia.seddly.service.billing.PlanOffer
import com.pearsonmedia.seddly.service.billing.PurchaseState
import com.pearsonmedia.seddly.service.billing.RestoreResult
import com.pearsonmedia.seddly.service.billing.VerificationState
import com.pearsonmedia.seddly.ui.AppLinks
import com.pearsonmedia.seddly.ui.components.Notice
import com.pearsonmedia.seddly.ui.components.Page
import com.pearsonmedia.seddly.ui.components.Panel
import com.pearsonmedia.seddly.ui.components.PrimaryButton
import com.pearsonmedia.seddly.ui.components.SeddlyScreen
import com.pearsonmedia.seddly.ui.openLink

@Composable
fun PaywallScreen(onClose: () -> Unit, viewModel: PaywallViewModel = hiltViewModel()) {
    val state by viewModel.uiState.collectAsStateWithLifecycle()
    val activity = LocalActivity.current
    val context = LocalContext.current
    PaywallContent(
        state = state,
        onClose = onClose,
        onPeriodChange = viewModel::onPeriodChange,
        onBuy = { offer -> activity?.let { viewModel.buy(it, offer) } },
        onRetry = viewModel::loadOffers,
        onRestore = viewModel::restore,
        onOpenLink = { context.openLink(it) }
    )
}

@Composable
internal fun PaywallContent(
    state: PaywallUiState,
    onClose: () -> Unit,
    onPeriodChange: (Boolean) -> Unit,
    onBuy: (PlanOffer) -> Unit,
    onRetry: () -> Unit,
    onRestore: () -> Unit,
    onOpenLink: (String) -> Unit
) {
    SeddlyScreen(stringResource(R.string.paywall_title), onClose, isClose = true) { padding ->
        Page(padding) {
            Text(
                stringResource(R.string.paywall_headline),
                style = MaterialTheme.typography.headlineMedium,
                modifier = Modifier.padding(bottom = 4.dp).semantics { heading() }
            )
            StatusMessage(state)
            when (state.offers) {
                OffersState.Loading -> CircularProgressIndicator(Modifier.align(Alignment.CenterHorizontally).padding(32.dp))
                OffersState.Unavailable -> Notice(
                    stringResource(R.string.paywall_unavailable), isError = true, action = stringResource(R.string.retry), onAction = onRetry
                )
                is OffersState.Ready -> {
                    PeriodPicker(state, onPeriodChange)
                    PlanCard(state, SubscriptionTier.PRO, R.string.paywall_pro_features, onBuy)
                    PlanCard(state, SubscriptionTier.PRO_PLUS, R.string.paywall_pro_plus_features, onBuy)
                }
            }
            FreeCard(isCurrent = state.currentTier == SubscriptionTier.FREE)
            FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.Center) {
                TextButton(onClick = onRestore) { Text(stringResource(R.string.paywall_restore)) }
                if (state.currentTier != SubscriptionTier.FREE) {
                    TextButton(onClick = { onOpenLink(AppLinks.SUBSCRIPTIONS) }) { Text(stringResource(R.string.paywall_manage)) }
                }
                TextButton(onClick = { onOpenLink(AppLinks.TERMS) }) { Text(stringResource(R.string.paywall_terms)) }
                TextButton(onClick = { onOpenLink(AppLinks.PRIVACY) }) { Text(stringResource(R.string.paywall_privacy)) }
            }
        }
    }
}

@Composable
private fun StatusMessage(state: PaywallUiState) {
    val purchase = state.purchase
    val isError = purchase is PurchaseState.Failed || state.restore == RestoreResult.FAILED
    val message = when {
        purchase is PurchaseState.Failed -> stringResource(
            when (purchase.reason) {
                BillingFailure.UNAVAILABLE -> R.string.paywall_store_unavailable
                BillingFailure.ALREADY_OWNED -> R.string.paywall_already_owned
                BillingFailure.SERVER_UNAVAILABLE -> R.string.paywall_server_unavailable
                BillingFailure.CANCELLED, BillingFailure.OTHER -> R.string.paywall_failed
            }
        )
        purchase == PurchaseState.Pending -> stringResource(R.string.paywall_pending)
        purchase is PurchaseState.Scheduled -> stringResource(R.string.paywall_scheduled, tierName(purchase.tier))
        purchase is PurchaseState.Completed && purchase.tier != SubscriptionTier.FREE ->
            stringResource(R.string.paywall_completed, tierName(purchase.tier))
        state.restore == RestoreResult.FAILED -> stringResource(R.string.paywall_store_unavailable)
        state.restore == RestoreResult.NOTHING_TO_RESTORE -> stringResource(R.string.paywall_nothing_to_restore)
        state.restore == RestoreResult.RESTORED -> stringResource(R.string.paywall_restored)
        else -> null
    }
    message?.let { Notice(it, isError = isError) }
    if (state.verification is VerificationState.Failed) {
        Notice("${stringResource(R.string.paywall_unverified)} ${stringResource(state.verification.reason.message)}", isError = true)
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun PeriodPicker(state: PaywallUiState, onChange: (Boolean) -> Unit) {
    SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth().height(IntrinsicSize.Max)) {
        SegmentedButton(
            selected = !state.yearly,
            onClick = { onChange(false) },
            shape = SegmentedButtonDefaults.itemShape(0, 2),
            modifier = Modifier.fillMaxHeight(),
            icon = {}
        ) { Text(stringResource(R.string.paywall_monthly)) }
        SegmentedButton(
            selected = state.yearly,
            onClick = { onChange(true) },
            shape = SegmentedButtonDefaults.itemShape(1, 2),
            modifier = Modifier.fillMaxHeight(),
            icon = {}
        ) {
            val saving = state.yearlySavingPercent?.let { stringResource(R.string.paywall_save, it) }
            Text(listOfNotNull(stringResource(R.string.paywall_yearly), saving).joinToString(" · "), textAlign = TextAlign.Center)
        }
    }
}

@Composable
private fun PlanCard(state: PaywallUiState, tier: SubscriptionTier, features: Int, onBuy: (PlanOffer) -> Unit) {
    val offer = state.offer(tier) ?: return
    val isActive = offer.productId == state.activeProductId
    Panel {
        Column(Modifier.padding(20.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(tierName(tier), style = MaterialTheme.typography.titleLarge)
            FlowRow(itemVerticalAlignment = Alignment.Bottom) {
                Text(offer.formattedPrice, style = MaterialTheme.typography.headlineMedium)
                Text(
                    stringResource(if (offer.yearly) R.string.paywall_per_year else R.string.paywall_per_month),
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.padding(start = 6.dp, bottom = 4.dp)
                )
            }
            Features(stringResource(features))
            if (isActive) {
                CurrentPlan()
            } else {
                val action = if (state.activeProductId == null) R.string.paywall_subscribe else R.string.paywall_switch
                PrimaryButton(
                    stringResource(action, tierName(tier)), { onBuy(offer) }, Modifier.fillMaxWidth(),
                    enabled = state.purchase != PurchaseState.InProgress
                )
                Text(
                    stringResource(
                        if (offer.yearly) R.string.paywall_terms_yearly else R.string.paywall_terms_monthly,
                        offer.formattedPrice
                    ),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }
        }
    }
}

@Composable
private fun FreeCard(isCurrent: Boolean) {
    Panel {
        Column(Modifier.padding(20.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(stringResource(R.string.paywall_free), style = MaterialTheme.typography.titleLarge)
            Features(pluralStringResource(R.plurals.paywall_free_features, SubscriptionTier.FREE_ACTIVE_LIMIT, SubscriptionTier.FREE_ACTIVE_LIMIT))
            if (isCurrent) CurrentPlan()
        }
    }
}

@Composable
private fun CurrentPlan() {
    Text(stringResource(R.string.paywall_current), style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.primary)
}

@Composable
private fun Features(lines: String) {
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        lines.lines().forEach { line ->
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Icon(Icons.Default.Check, contentDescription = null, Modifier.size(with(LocalDensity.current) { 22.sp.toDp() }), tint = MaterialTheme.colorScheme.primary)
                Text(line)
            }
        }
    }
}

@Composable
fun tierName(tier: SubscriptionTier): String = stringResource(
    when (tier) {
        SubscriptionTier.FREE -> R.string.paywall_free
        SubscriptionTier.PRO -> R.string.paywall_pro
        SubscriptionTier.PRO_PLUS -> R.string.paywall_pro_plus
    }
)
