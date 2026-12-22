package com.pearsonmedia.seddly.ui.screens.ledger

import androidx.annotation.StringRes
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.pearsonmedia.seddly.R
import com.pearsonmedia.seddly.data.local.dao.ProcessingQueueDao
import com.pearsonmedia.seddly.data.local.entity.CommitmentEntity
import com.pearsonmedia.seddly.data.local.entity.CommitmentStatus
import com.pearsonmedia.seddly.data.repository.CommitmentRepository
import com.pearsonmedia.seddly.domain.History
import com.pearsonmedia.seddly.domain.Snooze
import com.pearsonmedia.seddly.domain.TierProvider
import com.pearsonmedia.seddly.ui.UndoableChanges
import dagger.hilt.android.lifecycle.HiltViewModel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import javax.inject.Inject

data class LedgerUiState(
    /** After search, filter and sort. */
    val commitments: List<CommitmentEntity> = emptyList(),
    val searchQuery: String = "",
    val filter: LedgerFilter = LedgerFilter.ALL,
    val sort: SortOption = SortOption.STATUS,
    val overdueCount: Int = 0,
    val pendingCount: Int = 0,
    val totalCount: Int = 0,
    val isSelectionMode: Boolean = false,
    val selectedIds: Set<String> = emptySet(),
    val isLoading: Boolean = true,
    /** Screenshots and AI finds waiting in the review queue. */
    val reviewCount: Int = 0,
    /** Finished ones older than the plan shows. */
    val hiddenCount: Int = 0
)

/** [ALL] leaves out what is snoozed. */
enum class LedgerFilter(@param:StringRes val label: Int, val status: CommitmentStatus? = null) {
    ALL(R.string.filter_all),
    OVERDUE(R.string.status_overdue, CommitmentStatus.OVERDUE),
    PENDING(R.string.status_pending, CommitmentStatus.PENDING),
    FULFILLED(R.string.status_fulfilled, CommitmentStatus.FULFILLED),
    DISPUTED(R.string.status_disputed, CommitmentStatus.DISPUTED),
    DISMISSED(R.string.status_dismissed, CommitmentStatus.DISMISSED),
    SNOOZED(R.string.filter_snoozed)
}

enum class SortOption(@param:StringRes val label: Int) {
    STATUS(R.string.sort_status),
    DEADLINE(R.string.sort_deadline),
    ENTITY(R.string.sort_entity),
    DATE_ADDED(R.string.sort_added),
    AMOUNT(R.string.sort_amount)
}

/** Everything the user controls. One flow, so each change reaches the screen at once. */
private data class LedgerControls(
    val query: String = "",
    val filter: LedgerFilter = LedgerFilter.ALL,
    val sort: SortOption = SortOption.STATUS,
    val isSelecting: Boolean = false,
    val selectedIds: Set<String> = emptySet()
)

@HiltViewModel
class LedgerViewModel @Inject constructor(
    private val repository: CommitmentRepository,
    private val changes: UndoableChanges,
    queue: ProcessingQueueDao,
    tier: TierProvider
) : ViewModel() {

    private val controls = MutableStateFlow(LedgerControls())

    val uiState: StateFlow<LedgerUiState> = combine(
        repository.observeAll(),
        controls,
        repository.observeNeedingReview(),
        queue.observeNeedingUser(),
        tier.currentTier
    ) { stored, controls, found, screenshots, plan ->
        val now = System.currentTimeMillis()
        val history = History.of(stored, plan, now)
        val visible = history.shown.filter { controls.matches(it, now) }.sortedWith(controls.sort.comparator)
        LedgerUiState(
            commitments = visible,
            searchQuery = controls.query,
            filter = controls.filter,
            sort = controls.sort,
            overdueCount = stored.count { it.isOverdue },
            pendingCount = stored.count { it.status == CommitmentStatus.PENDING.value && !it.isOverdue },
            totalCount = stored.size,
            isSelectionMode = controls.isSelecting,
            // Only what is on screen, so a bulk action never hits a hidden row.
            selectedIds = controls.selectedIds intersect visible.mapTo(mutableSetOf()) { it.id },
            isLoading = false,
            reviewCount = found.size + screenshots.size,
            hiddenCount = history.hiddenCount
        )
    }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), LedgerUiState())

    fun onSearchQueryChanged(query: String) = controls.update { it.copy(query = query) }
    fun onFilterChanged(filter: LedgerFilter) = controls.update { it.copy(filter = filter) }
    fun onSortChanged(sort: SortOption) = controls.update { it.copy(sort = sort) }

    fun startSelection(id: String) = controls.update { it.copy(isSelecting = true, selectedIds = setOf(id)) }
    fun clearSelection() = controls.update { it.copy(isSelecting = false, selectedIds = emptySet()) }

    /** Deselecting the last one leaves selection mode. */
    fun toggleSelection(id: String) = controls.update {
        val ids = if (id in it.selectedIds) it.selectedIds - id else it.selectedIds + id
        it.copy(selectedIds = ids, isSelecting = ids.isNotEmpty())
    }

    fun finish(commitment: CommitmentEntity, status: CommitmentStatus) {
        viewModelScope.launch { changes.finish(listOf(commitment), status) }
    }

    fun finishSelected(status: CommitmentStatus) {
        val state = uiState.value
        clearSelection()
        viewModelScope.launch { changes.finish(state.commitments.filter { it.id in state.selectedIds }, status) }
    }

    fun snooze(commitment: CommitmentEntity) {
        viewModelScope.launch { changes.snooze(commitment, Snooze.days(3)) }
    }

    private fun LedgerControls.matches(commitment: CommitmentEntity, now: Long): Boolean {
        val text = query.trim()
        val inFilter = when (filter) {
            // A search looks through everything, so a snoozed item can still be found.
            LedgerFilter.ALL -> text.isNotEmpty() || !commitment.isSnoozed(now)
            LedgerFilter.SNOOZED -> commitment.isSnoozed(now)
            else -> commitment.status == filter.status?.value
        }
        return inFilter && (text.isEmpty() || listOf(commitment.entityName, commitment.summary, commitment.fullText, commitment.notes.orEmpty())
            .any { it.contains(text, ignoreCase = true) })
    }

    private val SortOption.comparator: Comparator<CommitmentEntity>
        get() = when (this) {
            SortOption.STATUS -> compareBy<CommitmentEntity> { ATTENTION.indexOf(CommitmentStatus.fromValue(it.status)) }
                .thenBy(nullsLast()) { it.deadline.takeIf { _ -> CommitmentStatus.fromValue(it.status) in ATTENTION.take(3) } }
                .thenByDescending { it.fulfilledAt ?: it.createdAt }
            SortOption.DEADLINE -> compareBy(nullsLast<Long>()) { it: CommitmentEntity -> it.deadline }.thenByDescending { it.createdAt }
            SortOption.ENTITY -> compareBy(String.CASE_INSENSITIVE_ORDER) { it: CommitmentEntity -> it.entityName }.thenByDescending { it.createdAt }
            SortOption.DATE_ADDED -> compareByDescending { it.createdAt }
            SortOption.AMOUNT -> compareByDescending(nullsFirst<Double>()) { it: CommitmentEntity -> it.dollarAmount }.thenByDescending { it.createdAt }
        }

    private companion object {
        /** What needs the user first. */
        val ATTENTION = listOf(
            CommitmentStatus.OVERDUE, CommitmentStatus.PENDING, CommitmentStatus.DISPUTED,
            CommitmentStatus.FULFILLED, CommitmentStatus.DISMISSED
        )
    }
}
