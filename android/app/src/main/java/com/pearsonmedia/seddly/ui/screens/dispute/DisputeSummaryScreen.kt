package com.pearsonmedia.seddly.ui.screens.dispute

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.pearsonmedia.seddly.R
import com.pearsonmedia.seddly.data.local.entity.CommitmentEntity
import com.pearsonmedia.seddly.data.local.entity.CommitmentStatus
import com.pearsonmedia.seddly.service.ai.AIExtractionService
import com.pearsonmedia.seddly.service.export.Export
import com.pearsonmedia.seddly.service.export.PdfDocuments
import com.pearsonmedia.seddly.ui.components.EmptyState
import com.pearsonmedia.seddly.ui.components.ExportActions
import com.pearsonmedia.seddly.ui.components.Loading
import com.pearsonmedia.seddly.ui.components.Notice
import com.pearsonmedia.seddly.ui.components.Page
import com.pearsonmedia.seddly.ui.components.Panel
import com.pearsonmedia.seddly.ui.components.PlanRequired
import com.pearsonmedia.seddly.ui.components.PrimaryButton
import com.pearsonmedia.seddly.ui.components.Rule
import com.pearsonmedia.seddly.ui.components.SecondaryButton
import com.pearsonmedia.seddly.ui.components.SectionTitle
import com.pearsonmedia.seddly.ui.components.SeddlyScreen
import com.pearsonmedia.seddly.ui.components.formatDay
import com.pearsonmedia.seddly.ui.label
import com.pearsonmedia.seddly.ui.share.TimelineText
import com.pearsonmedia.seddly.ui.theme.SeddlyTheme

@Composable
fun DisputeSummaryScreen(onBack: () -> Unit, onSeePlans: () -> Unit, viewModel: DisputeSummaryViewModel = hiltViewModel()) {
    val state by viewModel.uiState.collectAsStateWithLifecycle()
    BackHandler(enabled = state.step != SummaryStep.Choosing, onBack = viewModel::chooseAgain)
    DisputeContent(
        state, onToggle = viewModel::toggle, onWrite = viewModel::write, onTimeline = viewModel::makeTimeline,
        onChooseAgain = viewModel::chooseAgain, onBack = onBack, onSeePlans = onSeePlans
    )
}

@Composable
internal fun DisputeContent(
    state: DisputeUiState,
    onToggle: (String) -> Unit,
    onWrite: () -> Unit,
    onTimeline: () -> Unit,
    onChooseAgain: () -> Unit,
    onBack: () -> Unit,
    onSeePlans: () -> Unit
) {
    val step = state.step
    SeddlyScreen(stringResource(R.string.dispute_title), if (step == SummaryStep.Choosing) onBack else onChooseAgain) { padding ->
        val person = state.person
        when {
            state.isLoading -> Loading(Modifier.padding(padding))
            !state.isIncluded -> PlanRequired(R.string.dispute_title, onSeePlans, Modifier.padding(padding))
            person == null -> EmptyState(stringResource(R.string.person_gone), null, Modifier.padding(padding))
            step == SummaryStep.Writing -> Writing(onChooseAgain, Modifier.padding(padding))
            else -> Page(padding) {
                when (step) {
                    is SummaryStep.Written -> Result(person.name, step.text, isByAi = true)
                    is SummaryStep.Timeline -> {
                        val resources = LocalResources.current
                        if (step.failure != null) {
                            Notice(
                                stringResource(R.string.dispute_failed, stringResource(step.failure.message)), isError = true,
                                action = stringResource(R.string.retry), onAction = onWrite
                            )
                        }
                        Result(person.name, remember(step, resources) { TimelineText.build(resources, person.name, step.items) }, isByAi = false)
                    }
                    else -> Choice(state, onToggle, onWrite, onTimeline)
                }
            }
        }
    }
}

@Composable
private fun Choice(state: DisputeUiState, onToggle: (String) -> Unit, onWrite: () -> Unit, onTimeline: () -> Unit) {
    Text(stringResource(R.string.dispute_intro), color = SeddlyTheme.colors.muted)
    Panel {
        state.all.forEachIndexed { index, commitment ->
            if (index > 0) Rule()
            ChoiceRow(commitment, commitment.id !in state.excludedIds) { onToggle(commitment.id) }
        }
    }
    Notice(stringResource(R.string.dispute_consent))
    if (state.hasTooMany) {
        val limit = AIExtractionService.MAX_DISPUTE_ITEMS
        Notice(pluralStringResource(R.plurals.dispute_too_many, limit, limit), isError = true)
    }
    val count = state.chosen.size
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        PrimaryButton(
            pluralStringResource(R.plurals.dispute_write, count, count), onWrite, Modifier.fillMaxWidth(),
            enabled = count > 0 && !state.hasTooMany
        )
        SecondaryButton(stringResource(R.string.dispute_timeline), onTimeline, Modifier.fillMaxWidth(), enabled = count > 0)
    }
}

@Composable
private fun ChoiceRow(commitment: CommitmentEntity, isChecked: Boolean, onToggle: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().toggleable(value = isChecked, role = Role.Checkbox) { onToggle() }
            .heightIn(min = 48.dp).padding(horizontal = 16.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(14.dp)
    ) {
        // The whole row toggles, so the box itself takes no input.
        Checkbox(checked = isChecked, onCheckedChange = null)
        Column(Modifier.weight(1f)) {
            Text(commitment.summary, style = MaterialTheme.typography.bodyMedium)
            Text(
                "${formatDay(commitment.screenshotDate ?: commitment.createdAt)} · ${stringResource(CommitmentStatus.fromValue(commitment.status).label)}",
                style = MaterialTheme.typography.bodySmall, color = SeddlyTheme.colors.muted
            )
        }
    }
}

@Composable
private fun Writing(onCancel: () -> Unit, modifier: Modifier) = Column(
    modifier.fillMaxSize().padding(32.dp),
    horizontalAlignment = Alignment.CenterHorizontally,
    verticalArrangement = Arrangement.spacedBy(16.dp, Alignment.CenterVertically)
) {
    CircularProgressIndicator()
    Text(stringResource(R.string.dispute_writing), textAlign = TextAlign.Center, modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite })
    TextButton(onClick = onCancel) { Text(stringResource(R.string.cancel)) }
}

@Composable
private fun Result(name: String, text: String, isByAi: Boolean) {
    val resources = LocalResources.current
    val title = stringResource(R.string.dispute_document_title, name)
    if (isByAi) Notice(stringResource(R.string.dispute_check))
    SectionTitle(if (isByAi) R.string.dispute_by_ai else R.string.dispute_on_device)
    Panel { SelectionContainer { Text(text, style = MaterialTheme.typography.bodyMedium, modifier = Modifier.padding(16.dp)) } }
    ExportActions(
        fileName = stringResource(R.string.dispute_file_name), mimeType = "application/pdf",
        create = {
            Export(resources.getString(R.string.dispute_file_name), "application/pdf") { stream ->
                PdfDocuments.write(
                    title = title,
                    subtitle = resources.getString(
                        if (isByAi) R.string.dispute_document_made_ai else R.string.dispute_document_made, formatDay(System.currentTimeMillis())
                    ),
                    body = text,
                    footer = resources.getString(R.string.dispute_document_footer),
                    pageLabel = { page, count -> resources.getString(R.string.page_of, page, count) },
                    stream = stream
                )
            }
        }
    )
}
