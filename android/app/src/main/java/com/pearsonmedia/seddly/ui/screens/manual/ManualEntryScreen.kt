package com.pearsonmedia.seddly.ui.screens.manual

import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.pearsonmedia.seddly.R
import com.pearsonmedia.seddly.ui.components.CommitmentForm
import com.pearsonmedia.seddly.ui.components.CommitmentFormState
import com.pearsonmedia.seddly.ui.components.FreeLimitDialog
import com.pearsonmedia.seddly.ui.components.Page
import com.pearsonmedia.seddly.ui.components.PrimaryButton
import com.pearsonmedia.seddly.ui.components.SeddlyScreen

@Composable
fun ManualEntryScreen(
    onBack: () -> Unit,
    onSaved: (hasDeadline: Boolean) -> Unit,
    onSeePlans: () -> Unit,
    viewModel: ManualEntryViewModel = hiltViewModel()
) {
    val form by viewModel.form.collectAsStateWithLifecycle()
    val uiState by viewModel.uiState.collectAsStateWithLifecycle()
    LaunchedEffect(uiState.isSaved) { if (uiState.isSaved) onSaved(form.deadline != null) }
    CommitmentFormPage(
        title = stringResource(R.string.manual_title), form = form, showMissing = uiState.showMissing, isSaving = uiState.isSaving,
        onFormChange = viewModel::onFormChange, onSave = viewModel::save, onBack = onBack
    )
    if (uiState.limitReached) FreeLimitDialog(onSeePlans, viewModel::onLimitDismissed)
}

/** The form with a Save button, for a new commitment and for an existing one. */
@Composable
internal fun CommitmentFormPage(
    title: String,
    form: CommitmentFormState,
    showMissing: Boolean,
    isSaving: Boolean,
    onFormChange: (CommitmentFormState) -> Unit,
    onSave: () -> Unit,
    onBack: () -> Unit
) {
    SeddlyScreen(title, onBack) { padding ->
        Page(padding) {
            CommitmentForm(form, onFormChange, showMissing = showMissing)
            PrimaryButton(stringResource(R.string.save), onSave, Modifier.fillMaxWidth(), enabled = !isSaving)
        }
    }
}
