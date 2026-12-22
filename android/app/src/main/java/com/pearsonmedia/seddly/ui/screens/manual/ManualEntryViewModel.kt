package com.pearsonmedia.seddly.ui.screens.manual

import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.pearsonmedia.seddly.data.local.entity.CommitmentEntity
import com.pearsonmedia.seddly.data.local.entity.CommitmentSource
import com.pearsonmedia.seddly.data.repository.CommitmentRepository
import com.pearsonmedia.seddly.data.repository.SaveResult
import com.pearsonmedia.seddly.ui.components.CommitmentFormState
import dagger.hilt.android.lifecycle.HiltViewModel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import javax.inject.Inject

data class ManualEntryUiState(
    val isSaving: Boolean = false,
    val showMissing: Boolean = false,
    val limitReached: Boolean = false,
    /** Set only after the row is in the database. */
    val isSaved: Boolean = false
)

@HiltViewModel
class ManualEntryViewModel @Inject constructor(
    private val repository: CommitmentRepository,
    private val savedState: SavedStateHandle
) : ViewModel() {

    /** Kept in the saved state, so a half-typed entry survives the app being killed. */
    val form: StateFlow<CommitmentFormState> = savedState.getStateFlow(KEY_FORM, CommitmentFormState())

    private val _uiState = MutableStateFlow(ManualEntryUiState())
    val uiState: StateFlow<ManualEntryUiState> = _uiState.asStateFlow()

    fun onFormChange(value: CommitmentFormState) {
        savedState[KEY_FORM] = value
    }

    fun save() {
        val current = form.value
        if (!current.isValid) {
            _uiState.update { it.copy(showMissing = true) }
            return
        }
        if (_uiState.value.isSaving) return
        _uiState.update { it.copy(isSaving = true) }
        viewModelScope.launch {
            val result = repository.create(
                CommitmentEntity(
                    entityName = current.entityName.trim(),
                    summary = current.summary.trim(),
                    fullText = current.summary.trim(),
                    category = current.category.value,
                    deadline = current.deadline,
                    dollarAmount = current.dollarAmount,
                    notes = current.notes.trim().ifEmpty { null },
                    source = CommitmentSource.MANUAL.value,
                    confidenceScore = 10
                )
            )
            _uiState.update {
                it.copy(isSaving = false, isSaved = result is SaveResult.Saved, limitReached = result is SaveResult.LimitReached)
            }
        }
    }

    fun onLimitDismissed() = _uiState.update { it.copy(limitReached = false) }

    private companion object {
        const val KEY_FORM = "form"
    }
}
