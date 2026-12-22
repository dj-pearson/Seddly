package com.pearsonmedia.seddly.ui.screens.ledger

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.pearsonmedia.seddly.data.local.dao.ProcessingQueueDao
import com.pearsonmedia.seddly.data.local.entity.CommitmentEntity
import com.pearsonmedia.seddly.data.local.entity.CommitmentStatus
import com.pearsonmedia.seddly.data.repository.CommitmentRepository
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
    val selectedStatus: CommitmentStatus? = null,
    val sort: SortOption = SortOption.DATE_ADDED,
    val overdueCount: Int = 0,
    val totalCount: Int = 0,
    val isSelectionMode: Boolean = false,
    val selectedIds: Set<String> = emptySet(),
    val isLoading: Boolean = true,
    val stats: LedgerStats = LedgerStats(),
    /** Screenshots and AI finds waiting in the review queue. */
    val reviewCount: Int = 0
)

enum class SortOption(val displayName: String) {
    DATE_ADDED("Date Added"),
    DEADLINE("Deadline"),
    ENTITY("Entity"),
    STATUS("Status")
}

/** Everything the user controls. One flow, so each change reaches the screen at once. */
private data class LedgerControls(
    val query: String = "",
    val status: CommitmentStatus? = null,
    val sort: SortOption = SortOption.DATE_ADDED,
    val isSelecting: Boolean = false,
    val selectedIds: Set<String> = emptySet()
)

@HiltViewModel
class LedgerViewModel @Inject constructor(
    private val repository: CommitmentRepository,
    queue: ProcessingQueueDao
) : ViewModel() {

    private val controls = MutableStateFlow(LedgerControls())

    val uiState: StateFlow<LedgerUiState> = combine(
        repository.observeAll(),
        controls,
        repository.observeNeedingReview(),
        queue.observeNeedingUser()
    ) { commitments, controls, found, screenshots ->
        val visible = commitments.filter { controls.matches(it) }.sortedWith(controls.sort.comparator)
        LedgerUiState(
            commitments = visible,
            searchQuery = controls.query,
            selectedStatus = controls.status,
            sort = controls.sort,
            overdueCount = commitments.count { it.isOverdue },
            totalCount = commitments.size,
            isSelectionMode = controls.isSelecting,
            // Only what is on screen, so a bulk action never hits a hidden row.
            selectedIds = controls.selectedIds intersect visible.mapTo(mutableSetOf()) { it.id },
            isLoading = false,
            stats = LedgerStats.from(commitments),
            reviewCount = found.size + screenshots.size
        )
    }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), LedgerUiState())

    fun onSearchQueryChanged(query: String) = controls.update { it.copy(query = query) }
    fun onStatusFilterChanged(status: CommitmentStatus?) = controls.update { it.copy(status = status) }
    fun onSortChanged(sort: SortOption) = controls.update { it.copy(sort = sort) }

    fun startSelection(id: String) = controls.update { it.copy(isSelecting = true, selectedIds = setOf(id)) }
    fun clearSelection() = controls.update { it.copy(isSelecting = false, selectedIds = emptySet()) }

    /** Deselecting the last one leaves selection mode. */
    fun toggleSelection(id: String) = controls.update {
        val ids = if (id in it.selectedIds) it.selectedIds - id else it.selectedIds + id
        it.copy(selectedIds = ids, isSelecting = ids.isNotEmpty())
    }

    fun updateStatus(id: String, status: CommitmentStatus) {
        viewModelScope.launch { repository.updateStatus(id, status) }
    }

    fun bulkUpdateStatus(status: CommitmentStatus) {
        val ids = uiState.value.selectedIds
        clearSelection()
        viewModelScope.launch { repository.updateStatus(ids, status) }
    }

    private fun LedgerControls.matches(commitment: CommitmentEntity): Boolean {
        if (status != null && commitment.status != status.value) return false
        val text = query.trim()
        return text.isEmpty() || listOf(commitment.entityName, commitment.summary, commitment.fullText)
            .any { it.contains(text, ignoreCase = true) }
    }

    private val SortOption.comparator: Comparator<CommitmentEntity>
        get() = when (this) {
            SortOption.DATE_ADDED -> compareByDescending { it.createdAt }
            SortOption.DEADLINE -> compareBy(nullsLast()) { it.deadline }
            SortOption.ENTITY -> compareBy(String.CASE_INSENSITIVE_ORDER) { it.entityName }
            SortOption.STATUS -> compareBy { it.status }
        }
}
