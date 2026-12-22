package com.pearsonmedia.seddly.ui.screens.review

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.wrapContentWidth
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.pearsonmedia.seddly.R
import com.pearsonmedia.seddly.data.local.entity.CommitmentEntity
import com.pearsonmedia.seddly.data.local.entity.ProcessingQueueEntry
import com.pearsonmedia.seddly.data.local.entity.ProcessingStatus
import com.pearsonmedia.seddly.data.remote.ServiceFailure
import com.pearsonmedia.seddly.ui.components.EmptyState
import com.pearsonmedia.seddly.ui.components.FreeLimitDialog
import com.pearsonmedia.seddly.ui.components.Loading
import com.pearsonmedia.seddly.ui.components.Panel
import com.pearsonmedia.seddly.ui.components.READING_WIDTH
import com.pearsonmedia.seddly.ui.components.SeddlyScreen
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
    SeddlyScreen(stringResource(R.string.review_title), onBack) { padding ->
        when {
            state.isLoading -> Loading(Modifier.padding(padding))
            state.count == 0 ->
                EmptyState(stringResource(R.string.review_empty_title), stringResource(R.string.review_empty_text), Modifier.padding(padding))
            else -> LazyColumn(
                Modifier.fillMaxSize().padding(padding).wrapContentWidth().widthIn(max = READING_WIDTH),
                contentPadding = PaddingValues(start = 20.dp, end = 20.dp, top = 8.dp, bottom = 24.dp),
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
    Panel {
        Column(
            Modifier.fillMaxWidth().clickable(onClickLabel = stringResource(R.string.open), role = Role.Button, onClick = onOpen).padding(start = 16.dp, end = 16.dp, top = 16.dp),
            verticalArrangement = Arrangement.spacedBy(4.dp)
        ) {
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
    Panel {
        Column(
            Modifier.fillMaxWidth().clickable(onClickLabel = stringResource(R.string.review_open), role = Role.Button, onClick = onReview).padding(start = 16.dp, end = 16.dp, top = 16.dp),
            verticalArrangement = Arrangement.spacedBy(4.dp)
        ) {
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
