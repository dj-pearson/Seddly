package com.pearsonmedia.seddly.ui.screens.audit

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.ViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewModelScope
import com.pearsonmedia.seddly.R
import com.pearsonmedia.seddly.data.local.dao.PrivacyAuditDao
import com.pearsonmedia.seddly.data.local.entity.AuditEventType
import com.pearsonmedia.seddly.data.local.entity.PrivacyAuditEntry
import com.pearsonmedia.seddly.ui.components.Loading
import com.pearsonmedia.seddly.ui.components.READING_WIDTH
import com.pearsonmedia.seddly.ui.components.Rule
import com.pearsonmedia.seddly.ui.components.SeddlyScreen
import com.pearsonmedia.seddly.ui.components.formatDayAndTime
import com.pearsonmedia.seddly.ui.theme.SeddlyTheme
import dagger.hilt.android.lifecycle.HiltViewModel
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.stateIn
import javax.inject.Inject

@HiltViewModel
class AuditLogViewModel @Inject constructor(dao: PrivacyAuditDao) : ViewModel() {
    /** Null until loaded. */
    val entries: StateFlow<List<PrivacyAuditEntry>?> = dao.observeAll().stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), null)
}

@Composable
fun AuditLogScreen(onBack: () -> Unit, viewModel: AuditLogViewModel = hiltViewModel()) {
    val entries by viewModel.entries.collectAsStateWithLifecycle()
    AuditLogContent(entries, onBack)
}

@Composable
internal fun AuditLogContent(entries: List<PrivacyAuditEntry>?, onBack: () -> Unit) {
    SeddlyScreen(stringResource(R.string.audit_title), onBack) { padding ->
        if (entries == null) return@SeddlyScreen Loading(Modifier.padding(padding))
        Box(Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
            LazyColumn(Modifier.widthIn(max = READING_WIDTH).fillMaxSize().padding(horizontal = 20.dp), contentPadding = padding) {
                item(key = "intro") {
                    Text(
                        stringResource(if (entries.isEmpty()) R.string.audit_empty else R.string.audit_text),
                        color = SeddlyTheme.colors.muted, modifier = Modifier.padding(top = 8.dp, bottom = 16.dp)
                    )
                }
                items(entries, key = { it.id }) { Entry(it) }
                item(key = "limits") {
                    Text(
                        stringResource(R.string.audit_limits), style = MaterialTheme.typography.bodySmall, color = SeddlyTheme.colors.muted,
                        modifier = Modifier.padding(vertical = 24.dp)
                    )
                }
            }
        }
    }
}

@Composable
private fun Entry(entry: PrivacyAuditEntry) = Column(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}) {
    Column(Modifier.padding(vertical = 14.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
        val count = entry.itemCount
        Text(
            when (AuditEventType.entries.find { it.value == entry.eventType }) {
                AuditEventType.AI_EXTRACTION -> stringResource(R.string.audit_extraction)
                AuditEventType.DISPUTE_SUMMARY -> pluralStringResource(R.plurals.audit_dispute, count, count)
                AuditEventType.CLOUD_SYNC -> pluralStringResource(R.plurals.audit_sync, count, count)
                null -> stringResource(R.string.audit_other)
            },
            style = MaterialTheme.typography.titleSmall
        )
        Text(
            stringResource(
                R.string.audit_details, formatDayAndTime(entry.timestamp),
                pluralStringResource(R.plurals.audit_length, entry.textLengthSent, entry.textLengthSent)
            ),
            style = MaterialTheme.typography.bodySmall, color = SeddlyTheme.colors.muted
        )
    }
    Rule()
}
