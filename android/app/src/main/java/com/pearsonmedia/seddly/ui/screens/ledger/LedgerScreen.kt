package com.pearsonmedia.seddly.ui.screens.ledger

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.automirrored.filled.Sort
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.Image
import androidx.compose.material.icons.filled.Search
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.pearsonmedia.seddly.R
import com.pearsonmedia.seddly.data.local.entity.CommitmentStatus
import com.pearsonmedia.seddly.ui.components.CommitmentRow
import com.pearsonmedia.seddly.ui.components.EmptyState
import com.pearsonmedia.seddly.ui.components.Loading
import com.pearsonmedia.seddly.ui.components.PrimaryButton
import com.pearsonmedia.seddly.ui.components.READING_WIDTH
import com.pearsonmedia.seddly.ui.components.SecondaryButton
import com.pearsonmedia.seddly.ui.theme.SeddlyTheme

@Composable
fun LedgerScreen(
    onCommitmentClick: (String) -> Unit,
    onAddManualClick: () -> Unit,
    onImportClick: () -> Unit,
    onReviewClick: () -> Unit,
    onSeePlans: () -> Unit,
    viewModel: LedgerViewModel = hiltViewModel(),
    /** The commitment shown beside the list on a wide window. */
    openId: String? = null
) {
    val state by viewModel.uiState.collectAsStateWithLifecycle()
    var isSearching by rememberSaveable { mutableStateOf(false) }
    val closeSearch = {
        isSearching = false
        viewModel.onSearchQueryChanged("")
    }
    BackHandler(enabled = isSearching && !state.isSelectionMode, onBack = closeSearch)
    BackHandler(enabled = state.isSelectionMode, onBack = viewModel::clearSelection)

    Box(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing), contentAlignment = Alignment.TopCenter) {
        Column(Modifier.widthIn(max = READING_WIDTH).fillMaxSize()) {
            if (state.isSelectionMode) {
                SelectionBar(state.selectedIds.size, viewModel::clearSelection, viewModel::finishSelected)
            } else {
                Header(state, isSearching, { isSearching = true }, viewModel::onSortChanged, onImportClick, onAddManualClick)
            }
            if (isSearching) SearchField(state.searchQuery, viewModel::onSearchQueryChanged, closeSearch)
            if (state.totalCount > 0 && !state.isSelectionMode) Filters(state.filter, viewModel::onFilterChanged)
            if (state.reviewCount > 0 && !state.isSelectionMode) ReviewBanner(state.reviewCount, onReviewClick)

            when {
                state.isLoading -> Loading()
                state.totalCount == 0 -> EmptyLedger(onAddManualClick, onImportClick)
                state.commitments.isEmpty() && state.hiddenCount == 0 -> EmptyState(
                    stringResource(R.string.ledger_no_matches),
                    stringResource(if (state.filter == LedgerFilter.ALL && state.searchQuery.isBlank()) R.string.ledger_all_snoozed else R.string.ledger_no_matches_text)
                ) {
                    if (state.filter != LedgerFilter.ALL) {
                        SecondaryButton(stringResource(R.string.ledger_show_all), { viewModel.onFilterChanged(LedgerFilter.ALL) })
                    }
                }
                else -> LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 24.dp)) {
                    items(state.commitments, key = { it.id }) { commitment ->
                        CommitmentRow(
                            commitment = commitment,
                            isSelected = if (state.isSelectionMode) commitment.id in state.selectedIds else commitment.id == openId,
                            isSelectionMode = state.isSelectionMode,
                            onClick = {
                                if (state.isSelectionMode) viewModel.toggleSelection(commitment.id) else onCommitmentClick(commitment.id)
                            },
                            onSelect = {
                                if (state.isSelectionMode) viewModel.toggleSelection(commitment.id) else viewModel.startSelection(commitment.id)
                            },
                            onFulfil = { viewModel.finish(commitment, CommitmentStatus.FULFILLED) },
                            onDismiss = { viewModel.finish(commitment, CommitmentStatus.DISMISSED) },
                            onSnooze = { viewModel.snooze(commitment) },
                            modifier = Modifier.animateItem()
                        )
                    }
                    if (state.hiddenCount > 0) item(key = "hidden") { HiddenHistory(state.hiddenCount, onSeePlans) }
                }
            }
        }
    }
}

@Composable
private fun Header(
    state: LedgerUiState,
    isSearching: Boolean,
    onSearch: () -> Unit,
    onSort: (SortOption) -> Unit,
    onImport: () -> Unit,
    onAddManual: () -> Unit
) {
    Row(
        Modifier.fillMaxWidth().heightIn(min = 64.dp).padding(start = 20.dp, end = 12.dp, top = 8.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Column(Modifier.weight(1f)) {
            Text(
                stringResource(R.string.app_name),
                style = MaterialTheme.typography.headlineMedium,
                modifier = Modifier.semantics { heading() }
            )
            if (state.totalCount > 0) CountsLine(state.overdueCount, state.pendingCount)
        }
        if (state.totalCount > 0) {
            if (!isSearching) IconButton(onClick = onSearch) { Icon(Icons.Default.Search, stringResource(R.string.search)) }
            SortMenu(state.sort, onSort)
        }
        AddMenu(onImport, onAddManual)
    }
}

/** "1 overdue · 2 pending", with the numbers standing out. */
@Composable
private fun CountsLine(overdue: Int, pending: Int) {
    val parts = listOf(
        pluralStringResource(R.plurals.count_overdue, overdue, overdue) to overdue,
        pluralStringResource(R.plurals.count_pending, pending, pending) to pending
    )
    val ink = MaterialTheme.colorScheme.onSurface
    Text(
        buildAnnotatedString {
            parts.forEachIndexed { index, (text, count) ->
                if (index > 0) append(" · ")
                val start = text.indexOf(count.toString())
                // Keeps the number with its word when the line wraps.
                append(text.replace(' ', '\u00A0'))
                if (start >= 0) {
                    addStyle(SpanStyle(color = ink, fontWeight = FontWeight.Bold), length - text.length + start, length - text.length + start + count.toString().length)
                }
            }
        },
        style = MaterialTheme.typography.bodyMedium,
        color = SeddlyTheme.colors.muted
    )
}

@Composable
private fun SortMenu(sort: SortOption, onSort: (SortOption) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box {
        IconButton(onClick = { open = true }) { Icon(Icons.AutoMirrored.Filled.Sort, stringResource(R.string.sort)) }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            SortOption.entries.forEach { option ->
                DropdownMenuItem(
                    text = { Text(stringResource(option.label)) },
                    trailingIcon = if (option == sort) ({ Icon(Icons.Default.Check, contentDescription = null) }) else null,
                    onClick = {
                        open = false
                        onSort(option)
                    },
                    modifier = Modifier.semantics { selected = option == sort }
                )
            }
        }
    }
}

@Composable
private fun AddMenu(onImport: () -> Unit, onAddManual: () -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box {
        IconButton(onClick = { open = true }) {
            Box(Modifier.size(36.dp).background(SeddlyTheme.colors.accent, CircleShape), contentAlignment = Alignment.Center) {
                Icon(Icons.Default.Add, stringResource(R.string.manual_title), tint = Color.White)
            }
        }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            DropdownMenuItem(
                text = { Text(stringResource(R.string.import_screenshot)) },
                leadingIcon = { Icon(Icons.Default.Image, contentDescription = null) },
                onClick = {
                    open = false
                    onImport()
                }
            )
            DropdownMenuItem(
                text = { Text(stringResource(R.string.add_manually)) },
                leadingIcon = { Icon(Icons.Default.Edit, contentDescription = null) },
                onClick = {
                    open = false
                    onAddManual()
                }
            )
        }
    }
}

@Composable
private fun SearchField(query: String, onChange: (String) -> Unit, onClose: () -> Unit) {
    val focus = remember { FocusRequester() }
    val focusManager = LocalFocusManager.current
    // Only when it opens, so coming back from a commitment does not raise the keyboard again.
    var hasOpened by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        if (!hasOpened) focus.requestFocus()
        hasOpened = true
    }
    OutlinedTextField(
        value = query,
        onValueChange = onChange,
        placeholder = { Text(stringResource(R.string.search_hint)) },
        leadingIcon = { Icon(Icons.Default.Search, contentDescription = null) },
        trailingIcon = { IconButton(onClick = onClose) { Icon(Icons.Default.Close, stringResource(R.string.search_close)) } },
        singleLine = true,
        shape = MaterialTheme.shapes.medium,
        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
        keyboardActions = KeyboardActions(onSearch = { focusManager.clearFocus() }),
        modifier = Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 4.dp).focusRequester(focus)
    )
}

@Composable
private fun Filters(current: LedgerFilter, onChange: (LedgerFilter) -> Unit) {
    Row(
        Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(horizontal = 20.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp)
    ) {
        LedgerFilter.entries.forEach { filter ->
            FilterChip(
                selected = filter == current,
                onClick = { onChange(filter) },
                label = { Text(stringResource(filter.label)) },
                shape = CircleShape
            )
        }
    }
}

@Composable
private fun SelectionBar(count: Int, onClose: () -> Unit, onFinish: (CommitmentStatus) -> Unit) {
    Row(
        Modifier.fillMaxWidth().heightIn(min = 64.dp).padding(horizontal = 8.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        IconButton(onClick = onClose) { Icon(Icons.Default.Close, stringResource(R.string.selection_close)) }
        Text(
            pluralStringResource(R.plurals.selection_count, count, count),
            style = MaterialTheme.typography.titleMedium,
            modifier = Modifier.weight(1f).padding(horizontal = 4.dp)
        )
        TextButton(onClick = { onFinish(CommitmentStatus.DISMISSED) }) { Text(stringResource(R.string.dismiss)) }
        TextButton(onClick = { onFinish(CommitmentStatus.FULFILLED) }) { Text(stringResource(R.string.mark_fulfilled)) }
    }
}

@Composable
private fun ReviewBanner(count: Int, onClick: () -> Unit) {
    Row(
        Modifier
            .padding(horizontal = 20.dp, vertical = 8.dp)
            .fillMaxWidth()
            .background(SeddlyTheme.colors.accentWash, MaterialTheme.shapes.medium)
            .clickable(role = Role.Button, onClick = onClick)
            .heightIn(min = 48.dp)
            .padding(horizontal = 16.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Text(
            pluralStringResource(R.plurals.review_banner, count, count),
            style = MaterialTheme.typography.labelLarge,
            color = SeddlyTheme.colors.accentText,
            modifier = Modifier.weight(1f)
        )
        Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, contentDescription = null, tint = SeddlyTheme.colors.accentText)
    }
}

/** Says that older items exist rather than letting them seem lost. */
@Composable
internal fun HiddenHistory(count: Int, onSeePlans: () -> Unit) {
    Column(Modifier.fillMaxWidth().padding(20.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(
            pluralStringResource(R.plurals.history_hidden, count, count),
            style = MaterialTheme.typography.bodyMedium, color = SeddlyTheme.colors.muted
        )
        TextButton(onClick = onSeePlans, contentPadding = PaddingValues(0.dp)) { Text(stringResource(R.string.see_plans)) }
    }
}

@Composable
private fun EmptyLedger(onAdd: () -> Unit, onImport: () -> Unit) {
    EmptyState(stringResource(R.string.empty_ledger_title), stringResource(R.string.empty_ledger_text)) {
        PrimaryButton(stringResource(R.string.import_screenshot), onImport, Modifier.padding(top = 12.dp).fillMaxWidth(), icon = Icons.Default.Image)
        SecondaryButton(stringResource(R.string.add_manually), onAdd, Modifier.fillMaxWidth(), icon = Icons.Default.Edit)
    }
}
