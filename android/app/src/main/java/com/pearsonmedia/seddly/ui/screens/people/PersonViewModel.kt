package com.pearsonmedia.seddly.ui.screens.people

import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.pearsonmedia.seddly.data.local.dao.EntityDao
import com.pearsonmedia.seddly.data.repository.CommitmentRepository
import com.pearsonmedia.seddly.domain.History
import com.pearsonmedia.seddly.domain.PersonSummary
import com.pearsonmedia.seddly.domain.TierProvider
import dagger.hilt.android.lifecycle.HiltViewModel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.stateIn
import javax.inject.Inject

data class PersonUiState(
    /** Null after loading when the last commitment was deleted or moved to another name. */
    val person: PersonSummary? = null,
    /** What the plan shows of the timeline. The figures always count everything. */
    val history: History = History(emptyList(), 0),
    val hasDisputeTools: Boolean = false,
    val isLoading: Boolean = true
)

/** One person with everything they promised. Null when there is nothing left. */
fun observePerson(id: String, entities: EntityDao, repository: CommitmentRepository): Flow<PersonSummary?> =
    combine(entities.observeById(id), repository.observeAll()) { profile, commitments ->
        profile?.let { PersonSummary.of(listOf(it), commitments).singleOrNull() }
    }

@HiltViewModel
class PersonViewModel @Inject constructor(
    entities: EntityDao,
    repository: CommitmentRepository,
    tier: TierProvider,
    savedState: SavedStateHandle
) : ViewModel() {

    val uiState: StateFlow<PersonUiState> = combine(
        observePerson(checkNotNull(savedState[ARG_ID]), entities, repository), tier.currentTier
    ) { person, plan ->
        PersonUiState(person, History.of(person?.commitments.orEmpty(), plan), plan.hasDisputeTools, isLoading = false)
    }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), PersonUiState())

    companion object {
        const val ARG_ID = "personId"
    }
}
