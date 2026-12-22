package com.pearsonmedia.seddly.ui.screens.detail

import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.pearsonmedia.seddly.data.local.entity.CommitmentEntity
import com.pearsonmedia.seddly.data.local.entity.CommitmentStatus
import com.pearsonmedia.seddly.data.repository.CommitmentRepository
import com.pearsonmedia.seddly.di.ApplicationScope
import dagger.hilt.android.lifecycle.HiltViewModel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch
import javax.inject.Inject

data class DetailUiState(
    /** Null after loading when it was deleted or never existed. */
    val commitment: CommitmentEntity? = null,
    val isLoading: Boolean = true
)

@HiltViewModel
class CommitmentDetailViewModel @Inject constructor(
    private val repository: CommitmentRepository,
    @ApplicationScope private val appScope: CoroutineScope,
    savedState: SavedStateHandle
) : ViewModel() {

    private val id: String = checkNotNull(savedState[ARG_ID])

    val uiState: StateFlow<DetailUiState> = repository.observeById(id)
        .map { DetailUiState(commitment = it, isLoading = false) }
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), DetailUiState())

    fun updateStatus(status: CommitmentStatus) = edit { it.copy(status = status.value) }

    fun updateSummary(summary: String) {
        val trimmed = summary.trim()
        if (trimmed.isNotEmpty()) edit { it.copy(summary = trimmed) }
    }

    /** [deadline] as [com.pearsonmedia.seddly.domain.DeadlineRules.toMillis] stores it. */
    fun updateDeadline(deadline: Long) = edit { it.copy(deadline = deadline) }

    /** The screen closes at once, so this must outlive it. */
    fun delete() {
        appScope.launch { repository.delete(id) }
    }

    private fun edit(change: (CommitmentEntity) -> CommitmentEntity) {
        viewModelScope.launch { repository.update(id, change) }
    }

    companion object {
        const val ARG_ID = "commitmentId"
    }
}
