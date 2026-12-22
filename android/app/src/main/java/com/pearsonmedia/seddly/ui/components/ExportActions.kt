package com.pearsonmedia.seddly.ui.components

import android.content.ActivityNotFoundException
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.ActivityResultLauncher
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.SaveAlt
import androidx.compose.material.icons.filled.Share
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.pearsonmedia.seddly.R
import com.pearsonmedia.seddly.service.export.Export
import com.pearsonmedia.seddly.service.export.ExportFiles
import com.pearsonmedia.seddly.ui.startSafely
import kotlinx.coroutines.launch

private enum class ExportResult { SAVED, FAILED }

/** Save and Share for one document. [create] runs again after a place was picked, so nothing large waits in memory. */
@Composable
fun ExportActions(fileName: String, mimeType: String, create: suspend () -> Export, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val files = remember(context) { ExportFiles(context.applicationContext) }
    val scope = rememberCoroutineScope()
    val shareTitle = stringResource(R.string.share)
    var result by remember { mutableStateOf<ExportResult?>(null) }
    var isWorking by remember { mutableStateOf(false) }
    fun run(action: suspend () -> ExportResult?) {
        result = null
        isWorking = true
        scope.launch {
            result = action()
            isWorking = false
        }
    }
    val pickDestination = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument(mimeType)) { uri ->
        if (uri != null) run { if (files.save(create(), uri)) ExportResult.SAVED else ExportResult.FAILED }
    }
    Column(modifier, verticalArrangement = Arrangement.spacedBy(12.dp)) {
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            SecondaryButton(
                stringResource(R.string.save_to_phone),
                { if (!pickDestination.tryLaunch(fileName)) result = ExportResult.FAILED },
                enabled = !isWorking, icon = Icons.Default.SaveAlt
            )
            SecondaryButton(
                stringResource(R.string.share),
                {
                    run {
                        val intent = files.share(create(), shareTitle)
                        if (intent != null && context.startSafely(intent)) null else ExportResult.FAILED
                    }
                },
                enabled = !isWorking, icon = Icons.Default.Share
            )
        }
        when (result) {
            ExportResult.SAVED -> Notice(stringResource(R.string.export_saved))
            ExportResult.FAILED -> Notice(stringResource(R.string.export_failed), isError = true)
            null -> Unit
        }
    }
}

/** False when the phone has no file picker. */
private fun ActivityResultLauncher<String>.tryLaunch(name: String): Boolean = try {
    launch(name)
    true
} catch (_: ActivityNotFoundException) {
    false
}
