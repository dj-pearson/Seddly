package com.pearsonmedia.seddly.ui.screens.people

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.pearsonmedia.seddly.R
import com.pearsonmedia.seddly.domain.PersonSummary
import com.pearsonmedia.seddly.ui.components.EmptyState
import com.pearsonmedia.seddly.ui.components.Loading
import com.pearsonmedia.seddly.ui.components.READING_WIDTH
import com.pearsonmedia.seddly.ui.components.Rule
import com.pearsonmedia.seddly.ui.components.SecondaryButton
import com.pearsonmedia.seddly.ui.theme.SeddlyTheme

@Composable
fun PeopleScreen(onOpen: (String) -> Unit, viewModel: PeopleViewModel = hiltViewModel()) {
    val state by viewModel.uiState.collectAsStateWithLifecycle()
    PeopleContent(state, onOpen, viewModel::merge, viewModel::keepSeparate)
}

@Composable
internal fun PeopleContent(
    state: PeopleUiState,
    onOpen: (String) -> Unit,
    onMerge: (keep: PersonSummary, other: PersonSummary) -> Unit,
    onKeepSeparate: (Pair<PersonSummary, PersonSummary>) -> Unit
) {
    Box(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing), contentAlignment = Alignment.TopCenter) {
        Column(Modifier.widthIn(max = READING_WIDTH).fillMaxSize()) {
            Column(Modifier.heightIn(min = 64.dp).padding(start = 20.dp, end = 20.dp, top = 12.dp, bottom = 8.dp)) {
                Text(
                    stringResource(R.string.tab_people), style = MaterialTheme.typography.headlineMedium,
                    modifier = Modifier.semantics { heading() }
                )
                if (state.people.isNotEmpty()) {
                    Text(
                        pluralStringResource(R.plurals.people_count, state.people.size, state.people.size),
                        style = MaterialTheme.typography.bodyMedium, color = SeddlyTheme.colors.muted
                    )
                }
            }
            when {
                state.isLoading -> Loading()
                state.people.isEmpty() -> EmptyState(stringResource(R.string.people_empty_title), stringResource(R.string.people_empty_text))
                else -> LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 24.dp)) {
                    state.possibleDuplicate?.let { pair ->
                        item(key = "duplicate") { DuplicateCard(pair, onMerge, onKeepSeparate) }
                    }
                    items(state.people, key = { it.id }) { person -> PersonRow(person) { onOpen(person.id) } }
                }
            }
        }
    }
}

@Composable
private fun PersonRow(person: PersonSummary, onClick: () -> Unit) {
    Column(Modifier.clickable(role = Role.Button, onClick = onClick).padding(horizontal = 20.dp)) {
        Row(
            Modifier.fillMaxWidth().padding(vertical = 14.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(16.dp)
        ) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(person.name, style = MaterialTheme.typography.titleMedium)
                Text(
                    pluralStringResource(R.plurals.person_commitments, person.total, person.total),
                    style = MaterialTheme.typography.bodySmall, color = SeddlyTheme.colors.muted
                )
                if (person.overdueCount > 0) {
                    Text(
                        pluralStringResource(R.plurals.count_overdue, person.overdueCount, person.overdueCount),
                        style = MaterialTheme.typography.labelMedium, color = SeddlyTheme.colors.late.text
                    )
                }
            }
            val rate = person.fulfilmentRate
            Column(Modifier.widthIn(max = 140.dp), horizontalAlignment = Alignment.End) {
                if (rate != null) {
                    Text(stringResource(R.string.percent, rate), style = MaterialTheme.typography.titleLarge)
                    Text(stringResource(R.string.person_fulfilled), style = MaterialTheme.typography.bodySmall, color = SeddlyTheme.colors.muted)
                } else {
                    Text(stringResource(R.string.not_enough_data), textAlign = TextAlign.End, style = MaterialTheme.typography.bodySmall, color = SeddlyTheme.colors.muted)
                }
            }
        }
        Rule()
    }
}

@Composable
private fun DuplicateCard(
    pair: Pair<PersonSummary, PersonSummary>,
    onMerge: (PersonSummary, PersonSummary) -> Unit,
    onKeepSeparate: (Pair<PersonSummary, PersonSummary>) -> Unit
) {
    var isChoosing by rememberSaveable(pair.first.id, pair.second.id) { mutableStateOf(false) }
    val (first, second) = pair
    Column(
        Modifier.padding(horizontal = 20.dp, vertical = 8.dp).fillMaxWidth()
            .background(SeddlyTheme.colors.accentWash, MaterialTheme.shapes.medium).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        Text(stringResource(R.string.duplicate_question, first.name, second.name), style = MaterialTheme.typography.bodyMedium)
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            SecondaryButton(stringResource(R.string.merge), { isChoosing = true })
            TextButton(onClick = { onKeepSeparate(pair) }) { Text(stringResource(R.string.keep_separate)) }
        }
    }
    if (isChoosing) {
        val merge = { keep: PersonSummary, other: PersonSummary ->
            isChoosing = false
            onMerge(keep, other)
        }
        AlertDialog(
            onDismissRequest = { isChoosing = false },
            title = { Text(stringResource(R.string.merge_title)) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Text(stringResource(R.string.merge_text))
                    SecondaryButton(first.name, { merge(first, second) }, Modifier.fillMaxWidth())
                    SecondaryButton(second.name, { merge(second, first) }, Modifier.fillMaxWidth())
                }
            },
            confirmButton = { TextButton(onClick = { isChoosing = false }) { Text(stringResource(R.string.cancel)) } }
        )
    }
}
