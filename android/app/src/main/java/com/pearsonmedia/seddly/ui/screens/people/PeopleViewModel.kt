package com.pearsonmedia.seddly.ui.screens.people

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.pearsonmedia.seddly.data.local.dao.EntityDao
import com.pearsonmedia.seddly.data.repository.CommitmentRepository
import com.pearsonmedia.seddly.domain.PersonSummary
import com.pearsonmedia.seddly.service.EntityMergingService
import dagger.hilt.android.lifecycle.HiltViewModel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch
import javax.inject.Inject

data class PeopleUiState(
    val people: List<PersonSummary> = emptyList(),
    /** Two names that look like the same person or company. Asked about, never merged by itself. */
    val possibleDuplicate: Pair<PersonSummary, PersonSummary>? = null,
    val isLoading: Boolean = true
)

@HiltViewModel
class PeopleViewModel @Inject constructor(
    entities: EntityDao,
    repository: CommitmentRepository,
    private val merging: EntityMergingService
) : ViewModel() {

    private val notDuplicates = MutableStateFlow(emptySet<Set<String>>())

    val uiState: StateFlow<PeopleUiState> = combine(
        entities.observeAll(), repository.observeAll(), notDuplicates
    ) { profiles, commitments, rejected ->
        val people = PersonSummary.of(profiles, commitments)
        PeopleUiState(
            people = people.sortedBy { it.name.lowercase() },
            possibleDuplicate = merging.duplicates(people).firstOrNull { (a, b) -> setOf(a.id, b.id) !in rejected },
            isLoading = false
        )
    }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), PeopleUiState())

    fun merge(keep: PersonSummary, other: PersonSummary) {
        viewModelScope.launch { merging.merge(keep.id, other.id) }
    }

    /** For this visit only: the suggestion costs one tap and new commitments may change the answer. */
    fun keepSeparate(pair: Pair<PersonSummary, PersonSummary>) {
        notDuplicates.value += setOf(setOf(pair.first.id, pair.second.id))
    }
}
