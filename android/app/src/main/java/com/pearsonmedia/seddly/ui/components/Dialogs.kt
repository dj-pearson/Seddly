package com.pearsonmedia.seddly.ui.components

import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import com.pearsonmedia.seddly.R
import com.pearsonmedia.seddly.domain.SubscriptionTier

/** Shown instead of saving when the free plan is full. The form behind it keeps what was typed. */
@Composable
fun FreeLimitDialog(onSeePlans: () -> Unit, onDismiss: () -> Unit) {
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(R.string.limit_title)) },
        text = { Text(pluralStringResource(R.plurals.limit_text, SubscriptionTier.FREE_ACTIVE_LIMIT, SubscriptionTier.FREE_ACTIVE_LIMIT)) },
        confirmButton = {
            TextButton(onClick = {
                onDismiss()
                onSeePlans()
            }) { Text(stringResource(R.string.see_plans)) }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.not_now)) } }
    )
}
