package com.pearsonmedia.seddly.ui.screens.ledger

import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.FilterList
import androidx.compose.material.icons.filled.Image
import androidx.compose.material.icons.filled.Search
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.FloatingActionButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SearchBar
import androidx.compose.material3.SearchBarDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.pearsonmedia.seddly.R
import com.pearsonmedia.seddly.data.local.entity.CommitmentStatus
import com.pearsonmedia.seddly.ui.components.CommitmentCard
import com.pearsonmedia.seddly.ui.components.LedgerHeader

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun LedgerScreen(
    onCommitmentClick: (String) -> Unit,
    onAddManualClick: () -> Unit,
    onImportClick: () -> Unit,
    onReviewClick: () -> Unit,
    viewModel: LedgerViewModel = hiltViewModel()
) {
    val uiState by viewModel.uiState.collectAsStateWithLifecycle()
    var showSearch by remember { mutableStateOf(false) }
    var showFilterMenu by remember { mutableStateOf(false) }
    BackHandler(enabled = uiState.isSelectionMode, onBack = viewModel::clearSelection)

    Box(modifier = Modifier.fillMaxSize()) {
        Column(modifier = Modifier.fillMaxSize()) {
            // Top App Bar
            TopAppBar(
                title = {
                    Column {
                        Text("Ledger")
                        if (uiState.overdueCount > 0) {
                            Text(
                                text = "${uiState.overdueCount} overdue",
                                style = MaterialTheme.typography.labelSmall,
                                color = MaterialTheme.colorScheme.error
                            )
                        }
                    }
                },
                actions = {
                    IconButton(
                        onClick = { showSearch = !showSearch },
                        modifier = Modifier.semantics {
                            contentDescription = "Search commitments"
                        }
                    ) {
                        Icon(Icons.Default.Search, "Search")
                    }
                    Box {
                        IconButton(
                            onClick = { showFilterMenu = true },
                            modifier = Modifier.semantics {
                                contentDescription = "Filter commitments by status"
                            }
                        ) {
                            Icon(Icons.Default.FilterList, "Filter")
                        }
                        DropdownMenu(
                            expanded = showFilterMenu,
                            onDismissRequest = { showFilterMenu = false }
                        ) {
                            DropdownMenuItem(
                                text = { Text("All") },
                                onClick = {
                                    viewModel.onStatusFilterChanged(null)
                                    showFilterMenu = false
                                }
                            )
                            CommitmentStatus.entries.forEach { status ->
                                DropdownMenuItem(
                                    text = { Text(status.value.replaceFirstChar { it.uppercase() }) },
                                    onClick = {
                                        viewModel.onStatusFilterChanged(status)
                                        showFilterMenu = false
                                    }
                                )
                            }
                        }
                    }
                }
            )

            // Search bar
            AnimatedVisibility(
                visible = showSearch,
                enter = slideInVertically(),
                exit = slideOutVertically()
            ) {
                SearchBar(
                    inputField = {
                        SearchBarDefaults.InputField(
                            query = uiState.searchQuery,
                            onQueryChange = viewModel::onSearchQueryChanged,
                            onSearch = { showSearch = false },
                            expanded = false,
                            onExpandedChange = {},
                            placeholder = { Text("Search commitments...") },
                            trailingIcon = {
                                if (uiState.searchQuery.isNotEmpty()) {
                                    IconButton(onClick = { viewModel.onSearchQueryChanged("") }) {
                                        Icon(Icons.Default.Close, "Clear search")
                                    }
                                }
                            }
                        )
                    },
                    expanded = false,
                    onExpandedChange = {},
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp)
                ) {}
            }

            // Status filter chips
            if (uiState.selectedStatus != null) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp, vertical = 4.dp),
                    horizontalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    FilterChip(
                        selected = true,
                        onClick = { viewModel.onStatusFilterChanged(null) },
                        label = { Text(uiState.selectedStatus!!.value.replaceFirstChar { it.uppercase() }) },
                        trailingIcon = { Icon(Icons.Default.Close, "Clear filter", Modifier.size(16.dp)) }
                    )
                }
            }

            AnimatedVisibility(visible = uiState.isSelectionMode) {
                Row(
                    modifier = Modifier.fillMaxWidth().padding(start = 4.dp, end = 8.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    IconButton(onClick = viewModel::clearSelection) {
                        Icon(Icons.Default.Close, stringResource(R.string.selection_close))
                    }
                    Text(
                        stringResource(R.string.selection_count, uiState.selectedIds.size),
                        style = MaterialTheme.typography.labelLarge,
                        modifier = Modifier.weight(1f)
                    )
                    TextButton(onClick = { viewModel.bulkUpdateStatus(CommitmentStatus.FULFILLED) }) {
                        Text(stringResource(R.string.fulfill))
                    }
                    TextButton(onClick = { viewModel.bulkUpdateStatus(CommitmentStatus.DISMISSED) }) {
                        Text(stringResource(R.string.dismiss))
                    }
                }
            }

            if (uiState.reviewCount > 0 && !uiState.isSelectionMode) {
                Card(
                    onClick = onReviewClick,
                    modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp)
                ) {
                    Row(Modifier.padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
                        Text(
                            pluralStringResource(R.plurals.review_banner, uiState.reviewCount, uiState.reviewCount),
                            style = MaterialTheme.typography.titleSmall,
                            modifier = Modifier.weight(1f)
                        )
                        Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, contentDescription = null)
                    }
                }
            }

            // Content
            when {
                uiState.isLoading -> {
                    Box(
                        modifier = Modifier.fillMaxSize(),
                        contentAlignment = Alignment.Center
                    ) {
                        CircularProgressIndicator()
                    }
                }
                uiState.commitments.isEmpty() -> {
                    if (uiState.totalCount == 0) {
                        EmptyLedgerContent(onAddClick = onAddManualClick, onImportClick = onImportClick)
                    } else {
                        Box(Modifier.fillMaxSize().padding(32.dp), contentAlignment = Alignment.Center) {
                            Text(stringResource(R.string.ledger_no_matches))
                        }
                    }
                }
                else -> {
                    LazyColumn(
                        modifier = Modifier.fillMaxSize(),
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                        contentPadding = androidx.compose.foundation.layout.PaddingValues(
                            horizontal = 16.dp,
                            vertical = 8.dp
                        )
                    ) {
                        // Hero accountability header (US-136)
                        item(key = "hero-header") {
                            LedgerHeader(
                                pendingCount = uiState.stats.openCount,
                                fulfilledThisWeek = uiState.stats.fulfilledThisWeek,
                                totalThisWeek = uiState.stats.activeThisWeek,
                                streakDays = uiState.stats.streakDays,
                                weekly = uiState.stats.weekly
                            )
                        }
                        items(
                            items = uiState.commitments,
                            key = { it.id }
                        ) { commitment ->
                            CommitmentCard(
                                commitment = commitment,
                                isSelected = commitment.id in uiState.selectedIds,
                                isSelectionMode = uiState.isSelectionMode,
                                onClick = {
                                    if (uiState.isSelectionMode) {
                                        viewModel.toggleSelection(commitment.id)
                                    } else {
                                        onCommitmentClick(commitment.id)
                                    }
                                },
                                onLongClick = {
                                    if (!uiState.isSelectionMode) viewModel.startSelection(commitment.id)
                                },
                                onFulfill = { viewModel.updateStatus(commitment.id, CommitmentStatus.FULFILLED) },
                                onDismiss = { viewModel.updateStatus(commitment.id, CommitmentStatus.DISMISSED) }
                            )
                        }
                    }
                }
            }
        }

        if (!uiState.isSelectionMode && uiState.totalCount > 0) {
            var showAddMenu by remember { mutableStateOf(false) }
            Box(Modifier.align(Alignment.BottomEnd).padding(16.dp)) {
                FloatingActionButton(onClick = { showAddMenu = true }) {
                    Icon(Icons.Default.Add, stringResource(R.string.add))
                }
                DropdownMenu(expanded = showAddMenu, onDismissRequest = { showAddMenu = false }) {
                    DropdownMenuItem(
                        text = { Text(stringResource(R.string.import_screenshot)) },
                        leadingIcon = { Icon(Icons.Default.Image, contentDescription = null) },
                        onClick = {
                            showAddMenu = false
                            onImportClick()
                        }
                    )
                    DropdownMenuItem(
                        text = { Text(stringResource(R.string.add_manually)) },
                        leadingIcon = { Icon(Icons.Default.Edit, contentDescription = null) },
                        onClick = {
                            showAddMenu = false
                            onAddManualClick()
                        }
                    )
                }
            }
        }
    }
}

@Composable
internal fun EmptyLedgerContent(onAddClick: () -> Unit, onImportClick: () -> Unit) {
    Column(
        modifier = Modifier.fillMaxSize().padding(32.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center
    ) {
        Text(
            stringResource(R.string.empty_ledger_title),
            style = MaterialTheme.typography.headlineSmall,
            textAlign = TextAlign.Center
        )
        Spacer(Modifier.height(8.dp))
        Text(
            stringResource(R.string.empty_ledger_text),
            style = MaterialTheme.typography.bodyMedium,
            textAlign = TextAlign.Center,
            color = MaterialTheme.colorScheme.onSurfaceVariant
        )
        Spacer(Modifier.height(24.dp))
        Button(onClick = onImportClick) { Text(stringResource(R.string.import_screenshot)) }
        TextButton(onClick = onAddClick) { Text(stringResource(R.string.add_manually)) }
    }
}
