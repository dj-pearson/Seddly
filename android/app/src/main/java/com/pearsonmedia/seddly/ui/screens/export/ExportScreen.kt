package com.pearsonmedia.seddly.ui.screens.export

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.ViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewModelScope
import com.pearsonmedia.seddly.R
import com.pearsonmedia.seddly.data.repository.CommitmentRepository
import com.pearsonmedia.seddly.service.export.Export
import com.pearsonmedia.seddly.service.export.LedgerFormat
import com.pearsonmedia.seddly.ui.components.EmptyState
import com.pearsonmedia.seddly.ui.components.ExportActions
import com.pearsonmedia.seddly.ui.components.Loading
import com.pearsonmedia.seddly.ui.components.Page
import com.pearsonmedia.seddly.ui.components.Panel
import com.pearsonmedia.seddly.ui.components.SeddlyScreen
import com.pearsonmedia.seddly.ui.theme.SeddlyTheme
import dagger.hilt.android.lifecycle.HiltViewModel
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import javax.inject.Inject

@HiltViewModel
class ExportViewModel @Inject constructor(private val repository: CommitmentRepository) : ViewModel() {
    private val _count = MutableStateFlow<Int?>(null)

    /** Null until counted. */
    val count: StateFlow<Int?> = _count.asStateFlow()

    init {
        viewModelScope.launch { _count.value = repository.getAll().size }
    }

    suspend fun create(format: LedgerFormat): Export {
        val commitments = repository.getAll()
        return withContext(Dispatchers.Default) { format.export(commitments) }
    }
}

@Composable
fun ExportScreen(onBack: () -> Unit, viewModel: ExportViewModel = hiltViewModel()) {
    val count by viewModel.count.collectAsStateWithLifecycle()
    ExportContent(count, onBack, viewModel::create)
}

@Composable
internal fun ExportContent(count: Int?, onBack: () -> Unit, create: suspend (LedgerFormat) -> Export) {
    SeddlyScreen(stringResource(R.string.export_title), onBack) { padding ->
        when (count) {
            null -> Loading(Modifier.padding(padding))
            0 -> EmptyState(stringResource(R.string.export_empty), stringResource(R.string.export_empty_text), Modifier.padding(padding))
            else -> Page(padding) {
                Text(pluralStringResource(R.plurals.export_text, count, count), color = SeddlyTheme.colors.muted)
                Format(R.string.export_csv, R.string.export_csv_text, LedgerFormat.CSV, create)
                Format(R.string.export_json, R.string.export_json_text, LedgerFormat.JSON, create)
                Text(stringResource(R.string.export_warning), style = MaterialTheme.typography.bodySmall, color = SeddlyTheme.colors.muted)
            }
        }
    }
}

@Composable
private fun Format(title: Int, text: Int, format: LedgerFormat, create: suspend (LedgerFormat) -> Export) = Panel {
    Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(stringResource(title), style = MaterialTheme.typography.titleMedium, modifier = Modifier.semantics { heading() })
        Text(stringResource(text), style = MaterialTheme.typography.bodyMedium, color = SeddlyTheme.colors.muted)
        ExportActions(format.fileName(), format.mimeType, { create(format) }, Modifier.padding(top = 4.dp))
    }
}
