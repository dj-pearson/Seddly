package com.pearsonmedia.seddly.ui.screens.people

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.calculateEndPadding
import androidx.compose.foundation.layout.calculateStartPadding
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Description
import androidx.compose.material.icons.filled.MailOutline
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.pearsonmedia.seddly.R
import com.pearsonmedia.seddly.domain.PersonSummary
import com.pearsonmedia.seddly.ui.components.CommitmentRowContent
import com.pearsonmedia.seddly.ui.components.EmptyState
import com.pearsonmedia.seddly.ui.components.LabelledRow
import com.pearsonmedia.seddly.ui.components.Loading
import com.pearsonmedia.seddly.ui.components.Notice
import com.pearsonmedia.seddly.ui.components.Panel
import com.pearsonmedia.seddly.ui.components.READING_WIDTH
import com.pearsonmedia.seddly.ui.components.Rule
import com.pearsonmedia.seddly.ui.components.SecondaryButton
import com.pearsonmedia.seddly.ui.components.SectionTitle
import com.pearsonmedia.seddly.ui.components.SeddlyScreen
import com.pearsonmedia.seddly.ui.screens.ledger.HiddenHistory
import com.pearsonmedia.seddly.ui.theme.SeddlyTheme

@Composable
fun PersonScreen(
    onBack: () -> Unit,
    onOpenCommitment: (String) -> Unit,
    onDispute: (String) -> Unit,
    onLetter: (String) -> Unit,
    onSeePlans: () -> Unit,
    viewModel: PersonViewModel = hiltViewModel()
) {
    val state by viewModel.uiState.collectAsStateWithLifecycle()
    PersonContent(state, onBack, onOpenCommitment, onDispute, onLetter, onSeePlans)
}

@Composable
internal fun PersonContent(
    state: PersonUiState,
    onBack: () -> Unit,
    onOpenCommitment: (String) -> Unit,
    onDispute: (String) -> Unit,
    onLetter: (String) -> Unit,
    onSeePlans: () -> Unit
) {
    SeddlyScreen(stringResource(R.string.person_title), onBack) { padding ->
        val person = state.person
        val direction = LocalLayoutDirection.current
        when {
            state.isLoading -> Loading(Modifier.padding(padding))
            person == null -> EmptyState(stringResource(R.string.person_gone), null, Modifier.padding(padding))
            else -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
                LazyColumn(
                    Modifier.widthIn(max = READING_WIDTH).fillMaxSize(),
                    contentPadding = PaddingValues(
                        start = padding.calculateStartPadding(direction), end = padding.calculateEndPadding(direction),
                        top = padding.calculateTopPadding(), bottom = padding.calculateBottomPadding() + 24.dp
                    )
                ) {
                    item(key = "figures") {
                        Column(Modifier.padding(horizontal = 20.dp, vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(20.dp)) {
                            Figures(person)
                            DisputeTools(person, state.hasDisputeTools, onDispute, onLetter, onSeePlans)
                            SectionTitle(R.string.person_timeline)
                        }
                    }
                    items(state.history.shown, key = { it.id }) { commitment ->
                        Column(Modifier.clickable(role = Role.Button) { onOpenCommitment(commitment.id) }.padding(horizontal = 20.dp)) {
                            CommitmentRowContent(commitment, showName = false)
                            Rule()
                        }
                    }
                    if (state.history.hiddenCount > 0) item(key = "hidden") { HiddenHistory(state.history.hiddenCount, onSeePlans) }
                }
            }
        }
    }
}

@Composable
private fun Figures(person: PersonSummary) = Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
    Text(person.name, style = MaterialTheme.typography.headlineSmall, modifier = Modifier.semantics { heading() })
    Panel {
        Column(Modifier.fillMaxWidth().padding(16.dp).semantics(mergeDescendants = true) {}, verticalArrangement = Arrangement.spacedBy(2.dp)) {
            val rate = person.fulfilmentRate
            if (rate != null) {
                Text(stringResource(R.string.percent, rate), style = MaterialTheme.typography.displaySmall)
                Text(
                    pluralStringResource(R.plurals.person_rate, person.resolvedCount, person.fulfilledCount, person.resolvedCount),
                    style = MaterialTheme.typography.bodyMedium, color = SeddlyTheme.colors.muted
                )
            } else {
                Text(stringResource(R.string.not_enough_data), style = MaterialTheme.typography.titleLarge)
                Text(stringResource(R.string.not_enough_data_text), style = MaterialTheme.typography.bodyMedium, color = SeddlyTheme.colors.muted)
            }
        }
        Rule()
        Column(Modifier.padding(horizontal = 16.dp)) {
            LabelledRow(stringResource(R.string.person_total), person.total.toString())
            Rule()
            LabelledRow(stringResource(R.string.status_fulfilled), person.fulfilledCount.toString())
            Rule()
            LabelledRow(stringResource(R.string.status_overdue), person.overdueCount.toString())
            person.averageDaysToFulfil()?.let {
                Rule()
                LabelledRow(stringResource(R.string.person_average), pluralStringResource(R.plurals.days, it, it))
            }
        }
    }
}

@Composable
private fun DisputeTools(
    person: PersonSummary,
    isIncluded: Boolean,
    onDispute: (String) -> Unit,
    onLetter: (String) -> Unit,
    onSeePlans: () -> Unit
) {
    if (!isIncluded) {
        Notice(stringResource(R.string.dispute_tools_locked), action = stringResource(R.string.see_plans), onAction = onSeePlans)
        return
    }
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        SecondaryButton(stringResource(R.string.dispute_title), { onDispute(person.id) }, Modifier.fillMaxWidth(), icon = Icons.Default.Description)
        SecondaryButton(stringResource(R.string.letter_title), { onLetter(person.id) }, Modifier.fillMaxWidth(), icon = Icons.Default.MailOutline)
    }
}
