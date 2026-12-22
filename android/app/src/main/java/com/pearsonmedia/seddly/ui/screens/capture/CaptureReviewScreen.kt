package com.pearsonmedia.seddly.ui.screens.capture

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.ExpandLess
import androidx.compose.material.icons.filled.ExpandMore
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.pearsonmedia.seddly.R
import com.pearsonmedia.seddly.service.ai.AIExtractionService
import com.pearsonmedia.seddly.ui.components.CommitmentForm
import com.pearsonmedia.seddly.ui.components.CommitmentFormState
import com.pearsonmedia.seddly.ui.components.FreeLimitDialog
import com.pearsonmedia.seddly.ui.components.LocalImage

@Composable
fun CaptureReviewScreen(
    onClose: () -> Unit,
    onSaved: (hasDeadline: Boolean) -> Unit,
    onSeePlans: () -> Unit,
    viewModel: CaptureReviewViewModel = hiltViewModel()
) {
    val state by viewModel.uiState.collectAsStateWithLifecycle()
    LaunchedEffect(state.isSaved) { if (state.isSaved) onSaved(state.hasDeadline) }
    CaptureReviewContent(
        state = state,
        onFormChange = viewModel::onFormChange,
        onRemoveItem = viewModel::removeItem,
        onAnalyze = viewModel::analyzeWithAi,
        onSave = viewModel::save,
        onSeePlans = onSeePlans,
        onClose = onClose
    )
    if (state.limitReached) FreeLimitDialog(onSeePlans, viewModel::onLimitDismissed)
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun CaptureReviewContent(
    state: CaptureUiState,
    onFormChange: (Int, CommitmentFormState) -> Unit,
    onRemoveItem: (Int) -> Unit,
    onAnalyze: (String) -> Unit,
    onSave: () -> Unit,
    onSeePlans: () -> Unit,
    onClose: () -> Unit
) {
    var showConsent by rememberSaveable { mutableStateOf(false) }
    if (showConsent) return AiConsent(state.text, onSend = onAnalyze, onDismiss = { showConsent = false })
    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(stringResource(R.string.capture_title)) },
                navigationIcon = {
                    IconButton(onClick = onClose) { Icon(Icons.Default.Close, stringResource(R.string.close)) }
                }
            )
        }
    ) { padding ->
        if (state.isReading) {
            Box(Modifier.fillMaxSize().padding(padding), contentAlignment = Alignment.Center) {
                Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(16.dp)) {
                    CircularProgressIndicator()
                    Text(stringResource(R.string.capture_reading))
                }
            }
            return@Scaffold
        }
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
                .imePadding()
                .verticalScroll(rememberScrollState())
                .padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp)
        ) {
            Text(
                text = stringResource(
                    when {
                        state.readFailure != null -> state.readFailure.message
                        state.text.isBlank() -> R.string.capture_no_text
                        else -> R.string.capture_check
                    }
                ),
                color = if (state.readFailure != null) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite }
            )
            state.image?.let {
                LocalImage(it, stringResource(R.string.capture_image), Modifier.fillMaxWidth().heightIn(max = 260.dp))
            }
            if (state.text.isNotBlank()) {
                FoundText(state.text)
                AiSection(state, onStart = { showConsent = true }, onSeePlans = onSeePlans)
            }
            state.items.forEachIndexed { index, item ->
                if (state.items.size > 1) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(
                            stringResource(R.string.capture_item, index + 1, state.items.size),
                            style = MaterialTheme.typography.titleMedium,
                            modifier = Modifier.weight(1f)
                        )
                        TextButton(onClick = { onRemoveItem(index) }) { Text(stringResource(R.string.capture_remove_item)) }
                    }
                }
                if (item.draft.entityName == null && item.form.entityName.isBlank() && state.text.isNotBlank()) {
                    Text(stringResource(R.string.capture_no_name), style = MaterialTheme.typography.bodySmall)
                }
                CommitmentForm(item.form, { onFormChange(index, it) }, showMissing = state.showMissing)
            }
            Button(onClick = onSave, enabled = !state.isSaving, modifier = Modifier.fillMaxWidth()) {
                Text(pluralStringResource(R.plurals.capture_save, state.items.size, state.items.size))
            }
        }
    }
}

@Composable
private fun FoundText(text: String) {
    var expanded by rememberSaveable { mutableStateOf(false) }
    Card(onClick = { expanded = !expanded }, modifier = Modifier.fillMaxWidth()) {
        Row(Modifier.padding(horizontal = 16.dp, vertical = 12.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(stringResource(R.string.capture_text), style = MaterialTheme.typography.titleSmall, modifier = Modifier.weight(1f))
            Icon(if (expanded) Icons.Default.ExpandLess else Icons.Default.ExpandMore, contentDescription = null)
        }
        if (expanded) {
            Text(
                text, style = MaterialTheme.typography.bodyMedium,
                modifier = Modifier.padding(start = 16.dp, end = 16.dp, bottom = 16.dp)
            )
        }
    }
}

@Composable
private fun AiSection(state: CaptureUiState, onStart: () -> Unit, onSeePlans: () -> Unit) {
    if (state.canUseAi) {
        val isRunning = state.ai == AiState.Running
        OutlinedButton(onClick = onStart, enabled = !isRunning, modifier = Modifier.fillMaxWidth()) {
            if (isRunning) CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
            else Icon(Icons.Default.AutoAwesome, contentDescription = null, Modifier.size(18.dp))
            Text(
                stringResource(if (isRunning) R.string.capture_ai_running else R.string.capture_ai),
                modifier = Modifier.padding(start = 8.dp)
            )
        }
        val message = when (state.ai) {
            is AiState.Failed -> state.ai.reason.message
            AiState.NothingFound -> R.string.capture_ai_nothing
            else -> null
        }
        message?.let {
            Text(
                stringResource(it),
                color = if (state.ai is AiState.Failed) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite }
            )
        }
    } else if (state.showAiUpsell) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(
                stringResource(R.string.capture_ai_upsell),
                style = MaterialTheme.typography.bodySmall,
                modifier = Modifier.weight(1f)
            )
            TextButton(onClick = onSeePlans) { Text(stringResource(R.string.see_plans)) }
        }
    }
}

/** Shows exactly what will be sent, and lets the user take things out first. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun AiConsent(text: String, onSend: (String) -> Unit, onDismiss: () -> Unit) {
    var outgoing by rememberSaveable { mutableStateOf(text.take(AIExtractionService.MAX_TEXT_LENGTH)) }
    BackHandler(onBack = onDismiss)
    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(stringResource(R.string.capture_ai_consent_title)) },
                navigationIcon = {
                    IconButton(onClick = onDismiss) { Icon(Icons.Default.Close, stringResource(R.string.cancel)) }
                }
            )
        }
    ) { padding ->
        Column(
            Modifier.fillMaxSize().padding(padding).imePadding().padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp)
        ) {
            Text(stringResource(R.string.capture_ai_consent_text))
            OutlinedTextField(
                value = outgoing,
                onValueChange = { outgoing = it.take(AIExtractionService.MAX_TEXT_LENGTH) },
                label = { Text(stringResource(R.string.capture_text)) },
                modifier = Modifier.fillMaxWidth().weight(1f)
            )
            Button(
                enabled = outgoing.isNotBlank(),
                onClick = {
                    onDismiss()
                    onSend(outgoing)
                },
                modifier = Modifier.fillMaxWidth()
            ) { Text(stringResource(R.string.capture_ai_send)) }
        }
    }
}
