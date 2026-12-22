package com.pearsonmedia.seddly.ui.screens.review

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.pearsonmedia.seddly.R
import com.pearsonmedia.seddly.data.local.dao.ProcessingQueueDao
import com.pearsonmedia.seddly.data.local.entity.CommitmentEntity
import com.pearsonmedia.seddly.data.local.entity.ProcessingQueueEntry
import com.pearsonmedia.seddly.data.local.entity.ProcessingStatus
import com.pearsonmedia.seddly.data.repository.CommitmentRepository
import com.pearsonmedia.seddly.data.repository.SaveResult
import com.pearsonmedia.seddly.service.capture.ScanScheduler
import com.pearsonmedia.seddly.ui.UndoableChanges
import com.pearsonmedia.seddly.ui.UserMessage
import com.pearsonmedia.seddly.ui.UserMessages
import dagger.hilt.android.lifecycle.HiltViewModel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch
import javax.inject.Inject

data class ReviewQueueUiState(
    val isLoading: Boolean = true,
    /** Screenshots that were read but not analysed, and ones that failed. */
    val screenshots: List<ProcessingQueueEntry> = emptyList(),
    /** Found by the AI with medium confidence. */
    val commitments: List<CommitmentEntity> = emptyList(),
    val limitReached: Boolean = false
) {
    val count: Int get() = screenshots.size + commitments.size
}

@HiltViewModel
class ReviewQueueViewModel @Inject constructor(
    private val queue: ProcessingQueueDao,
    private val repository: CommitmentRepository,
    private val scans: ScanScheduler,
    private val changes: UndoableChanges,
    private val messages: UserMessages
) : ViewModel() {

    private val limitReached = MutableStateFlow(false)

    val uiState: StateFlow<ReviewQueueUiState> =
        combine(queue.observeNeedingUser(), repository.observeNeedingReview(), limitReached) { items, found, limit ->
            ReviewQueueUiState(isLoading = false, screenshots = items, commitments = found, limitReached = limit)
        }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), ReviewQueueUiState())

    fun keep(id: String) {
        viewModelScope.launch { limitReached.value = repository.keepReviewed(id) is SaveResult.LimitReached }
    }

    fun discardCommitment(id: String) {
        viewModelScope.launch { changes.delete(id) }
    }

    fun discardScreenshot(id: String) {
        viewModelScope.launch {
            val previous = queue.getById(id)?.processingStatus ?: return@launch
            queue.updateStatus(id, ProcessingStatus.SKIPPED.value)
            messages.show(
                UserMessage(undo = {
                    queue.updateStatus(id, previous)
                    true
                }) { it.getString(R.string.review_discarded) }
            )
        }
    }

    fun retry(id: String) {
        viewModelScope.launch {
            queue.retry(id)
            scans.scanNow()
        }
    }

    fun onLimitDismissed() {
        limitReached.value = false
    }
}
