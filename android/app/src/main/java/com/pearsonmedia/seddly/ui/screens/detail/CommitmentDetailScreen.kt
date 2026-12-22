package com.pearsonmedia.seddly.ui.screens.detail

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CalendarToday
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.filled.Share
import androidx.compose.material.icons.filled.Snooze
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.core.net.toUri
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.pearsonmedia.seddly.R
import com.pearsonmedia.seddly.data.local.entity.CommitmentCategory
import com.pearsonmedia.seddly.data.local.entity.CommitmentEntity
import com.pearsonmedia.seddly.data.local.entity.CommitmentSource
import com.pearsonmedia.seddly.data.local.entity.CommitmentStatus
import com.pearsonmedia.seddly.domain.DeadlineRules
import com.pearsonmedia.seddly.domain.Snooze
import com.pearsonmedia.seddly.ui.components.DeadlinePickerDialog
import com.pearsonmedia.seddly.ui.components.EmptyState
import com.pearsonmedia.seddly.ui.components.FreeLimitDialog
import com.pearsonmedia.seddly.ui.components.LabelledRow
import com.pearsonmedia.seddly.ui.components.Loading
import com.pearsonmedia.seddly.ui.components.LocalImage
import com.pearsonmedia.seddly.ui.components.Notice
import com.pearsonmedia.seddly.ui.components.Page
import com.pearsonmedia.seddly.ui.components.Panel
import com.pearsonmedia.seddly.ui.components.PrimaryButton
import com.pearsonmedia.seddly.ui.components.Rule
import com.pearsonmedia.seddly.ui.components.SecondaryButton
import com.pearsonmedia.seddly.ui.components.SectionTitle
import com.pearsonmedia.seddly.ui.components.SeddlyScreen
import com.pearsonmedia.seddly.ui.components.StatusTag
import com.pearsonmedia.seddly.ui.components.formatDay
import com.pearsonmedia.seddly.ui.components.formatMoney
import com.pearsonmedia.seddly.ui.components.formatShortDay
import com.pearsonmedia.seddly.ui.components.whenLabel
import com.pearsonmedia.seddly.ui.label
import com.pearsonmedia.seddly.ui.share.SharedText
import com.pearsonmedia.seddly.ui.startSafely
import com.pearsonmedia.seddly.ui.theme.SeddlyTheme

/** What the detail screen can do. Kept apart so the screen can be drawn without a view model. */
data class DetailActions(
    val onBack: () -> Unit = {},
    val onEdit: () -> Unit = {},
    val onStatus: (CommitmentStatus) -> Unit = {},
    val onSnooze: (Long) -> Unit = {},
    val onEndSnooze: () -> Unit = {},
    val onOpenPerson: () -> Unit = {},
    val onShareRecord: () -> Unit = {},
    val onShareReminder: () -> Unit = {},
    /** False when the phone has no calendar app. */
    val onAddToCalendar: () -> Boolean = { true },
    val onDelete: () -> Unit = {}
)

@Composable
fun CommitmentDetailScreen(
    onBack: () -> Unit,
    onEdit: (String) -> Unit,
    onOpenPerson: (String) -> Unit,
    onSeePlans: () -> Unit,
    viewModel: CommitmentDetailViewModel = hiltViewModel()
) {
    val state by viewModel.uiState.collectAsStateWithLifecycle()
    val context = LocalContext.current
    val resources = LocalResources.current
    val commitment = state.commitment
    DetailContent(
        state,
        DetailActions(
            onBack = onBack,
            onEdit = { commitment?.let { onEdit(it.id) } },
            onStatus = viewModel::setStatus,
            onSnooze = viewModel::snooze,
            onEndSnooze = viewModel::endSnooze,
            onOpenPerson = { state.personId?.let(onOpenPerson) },
            onShareRecord = {
                commitment?.let {
                    context.startSafely(SharedText.send(SharedText.record(resources, it), resources.getString(R.string.share_details)))
                }
            },
            onShareReminder = {
                commitment?.let {
                    context.startSafely(SharedText.send(SharedText.reminder(resources, it), resources.getString(R.string.share_reminder)))
                }
            },
            onAddToCalendar = { commitment?.let { SharedText.calendarEvent(resources, it) }?.let(context::startSafely) ?: true },
            onDelete = {
                viewModel.delete()
                onBack()
            }
        )
    )
    if (state.limitReached) FreeLimitDialog(onSeePlans, viewModel::onLimitDismissed)
}

@Composable
internal fun DetailContent(state: DetailUiState, actions: DetailActions) {
    val commitment = state.commitment
    SeddlyScreen(
        title = stringResource(R.string.detail_title),
        onBack = actions.onBack,
        actions = {
            if (commitment != null) {
                IconButton(onClick = actions.onEdit) { Icon(Icons.Default.Edit, stringResource(R.string.edit)) }
                MoreMenu(actions)
            }
        }
    ) { padding ->
        when {
            state.isLoading -> Loading(Modifier.padding(padding))
            commitment == null -> EmptyState(stringResource(R.string.detail_gone), null, Modifier.padding(padding))
            else -> Page(padding, spacing = Arrangement.spacedBy(20.dp)) {
                Summary(commitment, state.personId != null, actions)
                Actions(commitment, actions)
                Facts(commitment)
                TextSection(R.string.form_notes, commitment.notes)
                TextSection(R.string.detail_original, commitment.fullText.takeIf { it.trim() != commitment.summary.trim() })
                TextSection(R.string.detail_reasoning, commitment.aiReasoning)
                commitment.screenshotUri?.let {
                    LocalImage(it.toUri(), stringResource(R.string.detail_screenshot), Modifier.fillMaxWidth().heightIn(max = 480.dp))
                }
            }
        }
    }
}

@Composable
private fun Summary(commitment: CommitmentEntity, hasPerson: Boolean, actions: DetailActions) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        StatusTag(CommitmentStatus.fromValue(commitment.status))
        Text(commitment.summary, style = MaterialTheme.typography.headlineSmall, modifier = Modifier.semantics { heading() })
        Text(
            whenLabel(commitment),
            style = MaterialTheme.typography.titleSmall,
            color = if (commitment.isOverdue) SeddlyTheme.colors.late.text else SeddlyTheme.colors.muted
        )
        Box(
            Modifier.heightIn(min = 48.dp)
                .then(
                    if (hasPerson) Modifier.clickable(onClickLabel = stringResource(R.string.open_profile), role = Role.Button, onClick = actions.onOpenPerson)
                    else Modifier
                ),
            contentAlignment = Alignment.CenterStart
        ) {
            Text(
                commitment.entityName,
                style = MaterialTheme.typography.titleMedium,
                color = if (hasPerson) SeddlyTheme.colors.accentText else MaterialTheme.colorScheme.onSurface
            )
        }
    }
}

@Composable
private fun Actions(commitment: CommitmentEntity, actions: DetailActions) {
    val status = CommitmentStatus.fromValue(commitment.status)
    var hasNoCalendar by remember { mutableStateOf(false) }
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        if (commitment.isSnoozed()) {
            Notice(
                stringResource(R.string.snoozed_note, formatShortDay(commitment.snoozedUntil!!)),
                action = stringResource(R.string.end_snooze), onAction = actions.onEndSnooze
            )
        }
        if (status != CommitmentStatus.FULFILLED) {
            PrimaryButton(
                stringResource(R.string.mark_fulfilled), { actions.onStatus(CommitmentStatus.FULFILLED) },
                Modifier.fillMaxWidth(), icon = Icons.Default.Check
            )
        }
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            StatusMenu(status, actions.onStatus)
            if (DeadlineRules.isOpen(commitment.status) && !commitment.isSnoozed()) SnoozeMenu(actions.onSnooze)
            if (commitment.deadline != null && status != CommitmentStatus.FULFILLED && status != CommitmentStatus.DISMISSED) {
                SecondaryButton(
                    stringResource(R.string.add_to_calendar), { hasNoCalendar = !actions.onAddToCalendar() }, icon = Icons.Default.CalendarToday
                )
            }
        }
        if (hasNoCalendar) Notice(stringResource(R.string.no_calendar_app), isError = true)
    }
}

/** Pending and overdue are one choice, because the date decides between them. */
@Composable
private fun StatusMenu(current: CommitmentStatus, onStatus: (CommitmentStatus) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box {
        SecondaryButton(stringResource(R.string.change_status), { open = true })
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            listOf(
                CommitmentStatus.PENDING to R.string.status_open, CommitmentStatus.FULFILLED to R.string.status_fulfilled,
                CommitmentStatus.DISPUTED to R.string.status_disputed, CommitmentStatus.DISMISSED to R.string.status_dismissed
            ).forEach { (status, label) ->
                val isCurrent = status == current || status == CommitmentStatus.PENDING && current == CommitmentStatus.OVERDUE
                DropdownMenuItem(
                    text = { Text(stringResource(label)) },
                    trailingIcon = if (isCurrent) ({ Icon(Icons.Default.Check, contentDescription = null) }) else null,
                    onClick = {
                        open = false
                        if (!isCurrent) onStatus(status)
                    },
                    modifier = Modifier.semantics { selected = isCurrent }
                )
            }
        }
    }
}

@Composable
private fun SnoozeMenu(onSnooze: (Long) -> Unit) {
    var open by remember { mutableStateOf(false) }
    var pickDate by rememberSaveable { mutableStateOf(false) }
    Box {
        SecondaryButton(stringResource(R.string.snooze), { open = true }, icon = Icons.Default.Snooze)
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            Snooze.CHOICES.forEach { days ->
                DropdownMenuItem(
                    text = { Text(pluralStringResource(R.plurals.snooze_days, days, days)) },
                    onClick = {
                        open = false
                        onSnooze(Snooze.days(days))
                    }
                )
            }
            DropdownMenuItem(
                text = { Text(stringResource(R.string.form_pick_date)) },
                onClick = {
                    open = false
                    pickDate = true
                }
            )
        }
    }
    if (pickDate) {
        DeadlinePickerDialog(
            deadline = null,
            onPick = { onSnooze(Snooze.until(DeadlineRules.toLocalDate(it))) },
            onDismiss = { pickDate = false },
            futureOnly = true
        )
    }
}

@Composable
private fun Facts(commitment: CommitmentEntity) = Panel {
    Column(Modifier.padding(horizontal = 16.dp)) {
        LabelledRow(stringResource(R.string.form_deadline), commitment.deadline?.let(::formatDay) ?: stringResource(R.string.no_deadline))
        commitment.dollarAmount?.let {
            Rule()
            LabelledRow(stringResource(R.string.amount), formatMoney(it))
        }
        Rule()
        LabelledRow(stringResource(R.string.form_category), stringResource(CommitmentCategory.fromValue(commitment.category).label))
        Rule()
        LabelledRow(stringResource(R.string.detail_added), formatDay(commitment.createdAt))
        Rule()
        LabelledRow(stringResource(R.string.detail_source), stringResource(CommitmentSource.fromValue(commitment.source).label))
        commitment.screenshotDate?.let {
            Rule()
            LabelledRow(stringResource(R.string.detail_screenshot_date), formatDay(it))
        }
        if (commitment.source != CommitmentSource.MANUAL.value) {
            Rule()
            LabelledRow(stringResource(R.string.detail_confidence), stringResource(R.string.confidence_format, commitment.confidenceScore))
        }
    }
}

@Composable
private fun TextSection(title: Int, text: String?) {
    if (text.isNullOrBlank()) return
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        SectionTitle(title)
        SelectionContainer { Text(text, style = MaterialTheme.typography.bodyMedium) }
    }
}

@Composable
private fun MoreMenu(actions: DetailActions) {
    var open by remember { mutableStateOf(false) }
    var confirmDelete by rememberSaveable { mutableStateOf(false) }
    Box {
        IconButton(onClick = { open = true }) { Icon(Icons.Default.MoreVert, stringResource(R.string.more)) }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            DropdownMenuItem(
                text = { Text(stringResource(R.string.share_details)) },
                leadingIcon = { Icon(Icons.Default.Share, contentDescription = null) },
                onClick = {
                    open = false
                    actions.onShareRecord()
                }
            )
            DropdownMenuItem(
                text = { Text(stringResource(R.string.share_reminder)) },
                leadingIcon = { Icon(Icons.Default.Share, contentDescription = null) },
                onClick = {
                    open = false
                    actions.onShareReminder()
                }
            )
            DropdownMenuItem(
                text = { Text(stringResource(R.string.delete), color = MaterialTheme.colorScheme.error) },
                leadingIcon = { Icon(Icons.Default.Delete, contentDescription = null, tint = MaterialTheme.colorScheme.error) },
                onClick = {
                    open = false
                    confirmDelete = true
                }
            )
        }
    }
    if (confirmDelete) {
        AlertDialog(
            onDismissRequest = { confirmDelete = false },
            title = { Text(stringResource(R.string.delete_title)) },
            text = { Text(stringResource(R.string.delete_text)) },
            confirmButton = {
                TextButton(onClick = {
                    confirmDelete = false
                    actions.onDelete()
                }) { Text(stringResource(R.string.delete), color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = { TextButton(onClick = { confirmDelete = false }) { Text(stringResource(R.string.cancel)) } }
        )
    }
}
