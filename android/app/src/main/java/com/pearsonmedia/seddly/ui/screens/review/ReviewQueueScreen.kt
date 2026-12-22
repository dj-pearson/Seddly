package com.pearsonmedia.seddly.ui.screens.review

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material3.Card
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.pearsonmedia.seddly.R
import com.pearsonmedia.seddly.data.local.entity.CommitmentEntity
import com.pearsonmedia.seddly.data.local.entity.ProcessingQueueEntry
import com.pearsonmedia.seddly.data.local.entity.ProcessingStatus
import com.pearsonmedia.seddly.data.remote.ServiceFailure
import com.pearsonmedia.seddly.ui.components.FreeLimitDialog
import com.pearsonmedia.seddly.ui.components.dueLabel
import com.pearsonmedia.seddly.ui.components.formatDay
import com.pearsonmedia.seddly.ui.components.formatMoney

@Composable
fun ReviewQueueScreen(
    onBack: () -> Unit,
    onReviewScreenshot: (queueId: String) -> Unit,
    onOpenCommitment: (String) -> Unit,
    onSeePlans: () -> Unit,
    viewModel: ReviewQueueViewModel = hiltViewModel()
) {
    val state by viewModel.uiState.collectAsStateWithLifecycle()
    ReviewQueueContent(
        state = state,
        onBack = onBack,
        onReviewScreenshot = onReviewScreenshot,
        onDiscardScreenshot = viewModel::discardScreenshot,
        onRetry = viewModel::retry,
        onOpenCommitment = onOpenCommitment,
        onKeep = viewModel::keep,
        onDiscardCommitment = viewModel::discardCommitment
    )
    if (state.limitReached) FreeLimitDialog(onSeePlans, viewModel::onLimitDismissed)
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun ReviewQueueContent(
    state: ReviewQueueUiState,
    onBack: () -> Unit,
    onReviewScreenshot: (String) -> Unit,
    onDiscardScreenshot: (String) -> Unit,
    onRetry: (String) -> Unit,
    onOpenCommitment: (String) -> Unit,
    onKeep: (String) -> Unit,
    onDiscardCommitment: (String) -> Unit
) {
    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(stringResource(R.string.review_title)) },
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, stringResource(R.string.back))
                    }
                }
            )
        }
    ) { padding ->
        when {
            state.isLoading -> Box(Modifier.fillMaxSize().padding(padding), Alignment.Center) { CircularProgressIndicator() }
            state.count == 0 -> Column(
                Modifier.fillMaxSize().padding(padding).padding(32.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterVertically),
                horizontalAlignment = Alignment.CenterHorizontally
            ) {
                Text(stringResource(R.string.review_empty_title), style = MaterialTheme.typography.titleLarge)
                Text(
                    stringResource(R.string.review_empty_text),
                    textAlign = TextAlign.Center,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }
            else -> LazyColumn(
                Modifier.fillMaxSize().padding(padding),
                contentPadding = PaddingValues(16.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                items(state.commitments, key = { it.id }) { commitment ->
                    CommitmentReviewCard(
                        commitment,
                        onOpen = { onOpenCommitment(commitment.id) },
                        onKeep = { onKeep(commitment.id) },
                        onDiscard = { onDiscardCommitment(commitment.id) }
                    )
                }
                items(state.screenshots, key = { it.id }) { item ->
                    ScreenshotReviewCard(
                        item,
                        onReview = { onReviewScreenshot(item.id) },
                        onRetry = { onRetry(item.id) },
                        onDiscard = { onDiscardScreenshot(item.id) }
                    )
                }
            }
        }
    }
}

@Composable
private fun CommitmentReviewCard(
    commitment: CommitmentEntity,
    onOpen: () -> Unit,
    onKeep: () -> Unit,
    onDiscard: () -> Unit
) {
    Card(onClick = onOpen, modifier = Modifier.fillMaxWidth()) {
        Column(Modifier.padding(start = 16.dp, end = 16.dp, top = 16.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(commitment.entityName, style = MaterialTheme.typography.titleMedium)
            Text(commitment.summary)
            val details = listOfNotNull(
                commitment.deadline?.let { dueLabel(it) },
                commitment.dollarAmount?.let(::formatMoney),
                stringResource(R.string.confidence_description, commitment.confidenceScore)
            )
            Text(
                details.joinToString(" · "),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }
        Actions(R.string.review_keep, onKeep, onDiscard)
    }
}

@Composable
private fun ScreenshotReviewCard(
    item: ProcessingQueueEntry,
    onReview: () -> Unit,
    onRetry: () -> Unit,
    onDiscard: () -> Unit
) {
    val failure = ServiceFailure.fromName(item.lastError)
        .takeIf { item.processingStatus == ProcessingStatus.FAILED.value }
    Card(onClick = onReview, modifier = Modifier.fillMaxWidth()) {
        Column(Modifier.padding(start = 16.dp, end = 16.dp, top = 16.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(
                stringResource(R.string.review_captured, formatDay(item.screenshotDate)),
                style = MaterialTheme.typography.titleMedium
            )
            if (failure != null) {
                Text(stringResource(failure.message), color = MaterialTheme.colorScheme.error)
            } else {
                Text(item.extractedText.orEmpty(), maxLines = 3, overflow = TextOverflow.Ellipsis)
            }
        }
        if (failure != null) Actions(R.string.retry, onRetry, onDiscard) else Actions(R.string.review_open, onReview, onDiscard)
    }
}

@Composable
private fun Actions(primary: Int, onPrimary: () -> Unit, onDiscard: () -> Unit) {
    Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 4.dp), horizontalArrangement = Arrangement.End) {
        TextButton(onClick = onDiscard) { Text(stringResource(R.string.review_discard)) }
        TextButton(onClick = onPrimary) { Text(stringResource(primary)) }
    }
}
