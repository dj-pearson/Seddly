package com.pearsonmedia.seddly.ui.screens.detail

import androidx.activity.compose.BackHandler
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.res.stringResource
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewModelScope
import com.pearsonmedia.seddly.R
import com.pearsonmedia.seddly.data.repository.CommitmentRepository
import com.pearsonmedia.seddly.ui.components.CommitmentFormState
import com.pearsonmedia.seddly.ui.screens.manual.CommitmentFormPage
import dagger.hilt.android.lifecycle.HiltViewModel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import javax.inject.Inject

data class EditUiState(
    val showMissing: Boolean = false,
    val isSaving: Boolean = false,
    /** Set when the screen should close. */
    val isDone: Boolean = false,
    val isDeadlineNew: Boolean = false
)

@HiltViewModel
class EditCommitmentViewModel @Inject constructor(
    private val repository: CommitmentRepository,
    private val savedState: SavedStateHandle
) : ViewModel() {

    private val id: String = checkNotNull(savedState[CommitmentDetailViewModel.ARG_ID])
    private val original: StateFlow<CommitmentFormState?> = savedState.getStateFlow(KEY_ORIGINAL, null)

    /** Null until loaded. Kept in the saved state, so edits survive the app being killed. */
    val form: StateFlow<CommitmentFormState?> = savedState.getStateFlow(KEY_FORM, null)

    private val _uiState = MutableStateFlow(EditUiState())
    val uiState: StateFlow<EditUiState> = _uiState.asStateFlow()

    val hasChanges: Boolean get() = form.value != original.value

    init {
        if (form.value == null) {
            viewModelScope.launch {
                val loaded = repository.getById(id)?.let(CommitmentFormState::from)
                if (loaded == null) return@launch _uiState.update { it.copy(isDone = true) }
                savedState[KEY_ORIGINAL] = loaded
                savedState[KEY_FORM] = loaded
            }
        }
    }

    fun onFormChange(value: CommitmentFormState) {
        savedState[KEY_FORM] = value
    }

    fun save() {
        val current = form.value ?: return
        val before = original.value ?: return
        if (!current.isValid) return _uiState.update { it.copy(showMissing = true) }
        if (_uiState.value.isSaving) return
        _uiState.update { it.copy(isSaving = true) }
        viewModelScope.launch {
            if (hasChanges) repository.update(id) { current.applyTo(it, before) }
            _uiState.update {
                it.copy(isSaving = false, isDone = true, isDeadlineNew = current.deadline != null && current.deadline != before.deadline)
            }
        }
    }

    private companion object {
        const val KEY_FORM = "form"
        const val KEY_ORIGINAL = "original"
    }
}

@Composable
fun EditCommitmentScreen(onClose: (deadlineChanged: Boolean) -> Unit, viewModel: EditCommitmentViewModel = hiltViewModel()) {
    val form by viewModel.form.collectAsStateWithLifecycle()
    val state by viewModel.uiState.collectAsStateWithLifecycle()
    var askToDiscard by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(state.isDone) { if (state.isDone) onClose(state.isDeadlineNew) }
    val leave = { if (viewModel.hasChanges) askToDiscard = true else onClose(false) }
    BackHandler(onBack = leave)
    form?.let {
        CommitmentFormPage(
            title = stringResource(R.string.edit_title), form = it, showMissing = state.showMissing, isSaving = state.isSaving,
            onFormChange = viewModel::onFormChange, onSave = viewModel::save, onBack = leave
        )
    }
    if (askToDiscard) {
        AlertDialog(
            onDismissRequest = { askToDiscard = false },
            title = { Text(stringResource(R.string.discard_title)) },
            confirmButton = {
                TextButton(onClick = {
                    askToDiscard = false
                    onClose(false)
                }) { Text(stringResource(R.string.discard)) }
            },
            dismissButton = { TextButton(onClick = { askToDiscard = false }) { Text(stringResource(R.string.keep_editing)) } }
        )
    }
}
