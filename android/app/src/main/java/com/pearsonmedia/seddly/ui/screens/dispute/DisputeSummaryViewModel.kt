package com.pearsonmedia.seddly.ui.screens.dispute

import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.pearsonmedia.seddly.data.local.dao.EntityDao
import com.pearsonmedia.seddly.data.local.entity.CommitmentEntity
import com.pearsonmedia.seddly.data.remote.ApiResult
import com.pearsonmedia.seddly.data.remote.ServiceFailure
import com.pearsonmedia.seddly.data.repository.CommitmentRepository
import com.pearsonmedia.seddly.domain.PersonSummary
import com.pearsonmedia.seddly.domain.TierProvider
import com.pearsonmedia.seddly.service.ai.AIExtractionService
import com.pearsonmedia.seddly.ui.screens.people.PersonViewModel
import com.pearsonmedia.seddly.ui.screens.people.observePerson
import dagger.hilt.android.lifecycle.HiltViewModel
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import javax.inject.Inject

sealed interface SummaryStep {
    /** The user decides what goes into the summary. */
    data object Choosing : SummaryStep
    data object Writing : SummaryStep

    /** Written by the AI from [items]. */
    data class Written(val text: String, val items: List<CommitmentEntity>) : SummaryStep

    /** A plain timeline of [items], made on the phone. [failure] says why, or is null when the user asked for it. */
    data class Timeline(val items: List<CommitmentEntity>, val failure: ServiceFailure?) : SummaryStep
}

data class DisputeUiState(
    val person: PersonSummary? = null,
    val excludedIds: Set<String> = emptySet(),
    val step: SummaryStep = SummaryStep.Choosing,
    val isIncluded: Boolean = false,
    val isLoading: Boolean = true
) {
    /** Oldest first, the order of a timeline. */
    val all: List<CommitmentEntity> get() = person?.commitments.orEmpty().sortedBy { it.screenshotDate ?: it.createdAt }
    val chosen: List<CommitmentEntity> get() = all.filter { it.id !in excludedIds }
    val hasTooMany: Boolean get() = chosen.size > AIExtractionService.MAX_DISPUTE_ITEMS
}

@HiltViewModel
class DisputeSummaryViewModel @Inject constructor(
    entities: EntityDao,
    repository: CommitmentRepository,
    tier: TierProvider,
    private val ai: AIExtractionService,
    savedState: SavedStateHandle
) : ViewModel() {

    private data class Local(val excludedIds: Set<String> = emptySet(), val step: SummaryStep = SummaryStep.Choosing)

    private val local = MutableStateFlow(Local())
    private var request: Job? = null

    val uiState: StateFlow<DisputeUiState> = combine(
        observePerson(checkNotNull(savedState[PersonViewModel.ARG_ID]), entities, repository), tier.currentTier, local
    ) { person, plan, local ->
        DisputeUiState(person, local.excludedIds, local.step, plan.hasDisputeTools, isLoading = false)
    }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), DisputeUiState())

    fun toggle(id: String) = local.update {
        it.copy(excludedIds = if (id in it.excludedIds) it.excludedIds - id else it.excludedIds + id)
    }

    /** Sends exactly what is ticked. */
    fun write() {
        val state = uiState.value
        val person = state.person ?: return
        val items = state.chosen
        if (items.isEmpty() || state.hasTooMany || local.value.step == SummaryStep.Writing) return
        local.update { it.copy(step = SummaryStep.Writing) }
        request = viewModelScope.launch {
            val step = when (val result = ai.disputeSummary(person.name, items)) {
                is ApiResult.Success -> SummaryStep.Written(result.value.trim(), items)
                is ApiResult.Failure -> SummaryStep.Timeline(items, result.reason)
            }
            local.update { it.copy(step = step) }
        }
    }

    fun makeTimeline() {
        val items = uiState.value.chosen
        if (items.isNotEmpty()) local.update { it.copy(step = SummaryStep.Timeline(items, failure = null)) }
    }

    /** Also stops a request that is still running. */
    fun chooseAgain() {
        request?.cancel()
        local.update { it.copy(step = SummaryStep.Choosing) }
    }
}
