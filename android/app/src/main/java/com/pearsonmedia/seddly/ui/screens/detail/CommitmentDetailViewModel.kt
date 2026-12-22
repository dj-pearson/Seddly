package com.pearsonmedia.seddly.ui.screens.detail

import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.pearsonmedia.seddly.data.local.dao.EntityDao
import com.pearsonmedia.seddly.data.local.entity.CommitmentEntity
import com.pearsonmedia.seddly.data.local.entity.CommitmentStatus
import com.pearsonmedia.seddly.data.repository.CommitmentRepository
import com.pearsonmedia.seddly.data.repository.SaveResult
import com.pearsonmedia.seddly.di.ApplicationScope
import com.pearsonmedia.seddly.domain.EntityMatcher
import com.pearsonmedia.seddly.ui.UndoableChanges
import dagger.hilt.android.lifecycle.HiltViewModel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch
import javax.inject.Inject

data class DetailUiState(
    /** Null after loading when it was deleted or never existed. */
    val commitment: CommitmentEntity? = null,
    val personId: String? = null,
    val limitReached: Boolean = false,
    val isLoading: Boolean = true
)

@HiltViewModel
class CommitmentDetailViewModel @Inject constructor(
    private val repository: CommitmentRepository,
    private val changes: UndoableChanges,
    entities: EntityDao,
    @ApplicationScope private val appScope: CoroutineScope,
    savedState: SavedStateHandle
) : ViewModel() {

    private val id: String = checkNotNull(savedState[ARG_ID])
    private val limitReached = MutableStateFlow(false)

    val uiState: StateFlow<DetailUiState> = combine(
        repository.observeById(id), entities.observeAll(), limitReached
    ) { commitment, people, limited ->
        val key = commitment?.let { EntityMatcher.key(it.entityName) }
        DetailUiState(
            commitment = commitment,
            personId = people.find { EntityMatcher.key(it.name) == key }?.id,
            limitReached = limited,
            isLoading = false
        )
    }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), DetailUiState())

    fun setStatus(status: CommitmentStatus) {
        val current = uiState.value.commitment ?: return
        viewModelScope.launch {
            if (status == CommitmentStatus.FULFILLED || status == CommitmentStatus.DISMISSED) {
                changes.finish(listOf(current), status)
            } else if (repository.updateStatus(id, status) is SaveResult.LimitReached) {
                limitReached.value = true
            }
        }
    }

    fun onLimitDismissed() {
        limitReached.value = false
    }

    fun snooze(until: Long) {
        val current = uiState.value.commitment ?: return
        viewModelScope.launch { changes.snooze(current, until) }
    }

    fun endSnooze() {
        viewModelScope.launch { repository.snooze(id, null) }
    }

    /** The screen closes at once, so this must outlive it. */
    fun delete() {
        appScope.launch { changes.delete(id) }
    }

    companion object {
        const val ARG_ID = "commitmentId"
    }
}
