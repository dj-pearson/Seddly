package com.pearsonmedia.seddly.ui.screens.letter

import android.content.ClipData
import android.os.Build
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ContentCopy
import androidx.compose.material.icons.filled.Share
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.ClipEntry
import androidx.compose.ui.platform.LocalClipboard
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.unit.dp
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewModelScope
import com.pearsonmedia.seddly.R
import com.pearsonmedia.seddly.data.local.dao.EntityDao
import com.pearsonmedia.seddly.data.local.entity.CommitmentCategory
import com.pearsonmedia.seddly.data.repository.CommitmentRepository
import com.pearsonmedia.seddly.data.settings.AppSettings
import com.pearsonmedia.seddly.domain.PersonSummary
import com.pearsonmedia.seddly.domain.TierProvider
import com.pearsonmedia.seddly.ui.components.CategoryField
import com.pearsonmedia.seddly.ui.components.EmptyState
import com.pearsonmedia.seddly.ui.components.Loading
import com.pearsonmedia.seddly.ui.components.Notice
import com.pearsonmedia.seddly.ui.components.Page
import com.pearsonmedia.seddly.ui.components.Panel
import com.pearsonmedia.seddly.ui.components.PlanRequired
import com.pearsonmedia.seddly.ui.components.PrimaryButton
import com.pearsonmedia.seddly.ui.components.SecondaryButton
import com.pearsonmedia.seddly.ui.components.SectionTitle
import com.pearsonmedia.seddly.ui.components.SeddlyScreen
import com.pearsonmedia.seddly.ui.screens.people.PersonViewModel
import com.pearsonmedia.seddly.ui.screens.people.observePerson
import com.pearsonmedia.seddly.ui.share.LetterText
import com.pearsonmedia.seddly.ui.share.SharedText
import com.pearsonmedia.seddly.ui.startSafely
import com.pearsonmedia.seddly.ui.theme.SeddlyTheme
import dagger.hilt.android.lifecycle.HiltViewModel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch
import javax.inject.Inject

data class LetterUiState(
    val person: PersonSummary? = null,
    val category: CommitmentCategory = CommitmentCategory.UNCATEGORIZED,
    val sender: String = "",
    val isIncluded: Boolean = false,
    val isLoading: Boolean = true
)

@HiltViewModel
class LetterViewModel @Inject constructor(
    entities: EntityDao,
    repository: CommitmentRepository,
    tier: TierProvider,
    private val settings: AppSettings,
    savedState: SavedStateHandle
) : ViewModel() {

    private val category = MutableStateFlow<CommitmentCategory?>(null)

    /** Null until the saved name is loaded. Kept here, because writing to disk is too slow to type against. */
    private val sender = MutableStateFlow<String?>(null)

    val uiState: StateFlow<LetterUiState> = combine(
        observePerson(checkNotNull(savedState[PersonViewModel.ARG_ID]), entities, repository), tier.currentTier, category, sender
    ) { person, plan, picked, name ->
        LetterUiState(
            person = person,
            category = picked ?: person?.let(LetterText::suggestedCategory) ?: CommitmentCategory.UNCATEGORIZED,
            sender = name.orEmpty(),
            isIncluded = plan.hasDisputeTools,
            isLoading = name == null
        )
    }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), LetterUiState())

    init {
        viewModelScope.launch { sender.value = settings.current().senderName }
    }

    fun onCategoryChange(value: CommitmentCategory) {
        category.value = value
    }

    fun onSenderChange(value: String) {
        val name = value.take(MAX_NAME)
        sender.value = name
        viewModelScope.launch { settings.setSenderName(name.trim()) }
    }

    private companion object {
        const val MAX_NAME = 100
    }
}

@Composable
fun LetterScreen(onBack: () -> Unit, onSeePlans: () -> Unit, viewModel: LetterViewModel = hiltViewModel()) {
    val state by viewModel.uiState.collectAsStateWithLifecycle()
    LetterContent(state, viewModel::onCategoryChange, viewModel::onSenderChange, onBack, onSeePlans)
}

@Composable
internal fun LetterContent(
    state: LetterUiState,
    onCategory: (CommitmentCategory) -> Unit,
    onSender: (String) -> Unit,
    onBack: () -> Unit,
    onSeePlans: () -> Unit
) {
    SeddlyScreen(stringResource(R.string.letter_title), onBack) { padding ->
        val person = state.person
        when {
            state.isLoading -> Loading(Modifier.padding(padding))
            !state.isIncluded -> PlanRequired(R.string.letter_title, onSeePlans, Modifier.padding(padding))
            person == null || LetterText.outstanding(person).isEmpty() ->
                EmptyState(stringResource(R.string.letter_nothing_open), stringResource(R.string.letter_nothing_open_text), Modifier.padding(padding))
            else -> Page(padding) { Letter(person, state, onCategory, onSender) }
        }
    }
}

@Composable
private fun Letter(person: PersonSummary, state: LetterUiState, onCategory: (CommitmentCategory) -> Unit, onSender: (String) -> Unit) {
    val context = LocalContext.current
    val resources = LocalResources.current
    val clipboard = LocalClipboard.current
    val scope = rememberCoroutineScope()
    var isCopied by remember(state) { mutableStateOf(false) }
    val sender = state.sender.trim()
    val letter = remember(person, state.category, sender, resources) {
        LetterText.build(resources, person, state.category, sender.ifEmpty { resources.getString(R.string.letter_name_missing) })
    }
    val title = stringResource(R.string.letter_title)

    Text(stringResource(R.string.letter_intro), color = SeddlyTheme.colors.muted)
    CategoryField(state.category, LetterText.CATEGORIES, R.string.letter_kind, R.string.letter_kind_general, onCategory)
    OutlinedTextField(
        value = state.sender,
        onValueChange = onSender,
        label = { Text(stringResource(R.string.letter_sender)) },
        supportingText = if (sender.isEmpty()) ({ Text(stringResource(R.string.letter_sender_missing)) }) else null,
        isError = sender.isEmpty(),
        singleLine = true,
        keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Words),
        modifier = Modifier.fillMaxWidth()
    )
    SectionTitle(R.string.preview)
    Panel { SelectionContainer { Text(letter, style = MaterialTheme.typography.bodyMedium, modifier = Modifier.padding(16.dp)) } }
    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        PrimaryButton(
            stringResource(R.string.share), { context.startSafely(SharedText.send(letter, title)) },
            enabled = sender.isNotEmpty(), icon = Icons.Default.Share
        )
        SecondaryButton(
            stringResource(R.string.copy),
            {
                scope.launch {
                    clipboard.setClipEntry(ClipEntry(ClipData.newPlainText(title, letter)))
                    // Newer versions of Android confirm it themselves.
                    isCopied = Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU
                }
            },
            enabled = sender.isNotEmpty(), icon = Icons.Default.ContentCopy
        )
    }
    if (isCopied) Notice(stringResource(R.string.copied))
}
