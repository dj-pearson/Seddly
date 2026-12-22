package com.pearsonmedia.seddly.ui.screens.settings

import android.Manifest
import android.app.Activity
import android.os.Build
import android.text.format.DateUtils
import androidx.activity.compose.LocalActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.clickable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Card
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ListItem
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.pearsonmedia.seddly.BuildConfig
import com.pearsonmedia.seddly.R
import com.pearsonmedia.seddly.service.auth.SignInResult
import com.pearsonmedia.seddly.service.capture.PhotoAccess
import com.pearsonmedia.seddly.ui.openAppSettings
import com.pearsonmedia.seddly.ui.openNotificationSettings
import com.pearsonmedia.seddly.ui.screens.paywall.tierName

/** What the settings rows can do. Kept apart so the screen can be drawn without a view model. */
data class SettingsActions(
    val onSeePlans: () -> Unit = {},
    val onAutoScan: (Boolean) -> Unit = {},
    val onAutoAnalyze: (Boolean) -> Unit = {},
    val onScanNow: () -> Unit = {},
    val onPhotoAccess: () -> Unit = {},
    val onOpenAppSettings: () -> Unit = {},
    val onReminders: (Boolean) -> Unit = {},
    val onOpenNotificationSettings: () -> Unit = {},
    val onSignIn: () -> Unit = {},
    val onSignOut: () -> Unit = {},
    val onSyncNow: () -> Unit = {},
    val onDeleteAll: () -> Unit = {}
)

@Composable
fun SettingsScreen(onSeePlans: () -> Unit, viewModel: SettingsViewModel = hiltViewModel()) {
    val state by viewModel.uiState.collectAsStateWithLifecycle()
    val activity: Activity? = LocalActivity.current
    val context = LocalContext.current
    LifecycleResumeEffect(Unit) {
        viewModel.refreshPermissions()
        onPauseOrDispose {}
    }
    val photoPermission = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {
        viewModel.refreshPermissions()
        // Any grant is enough: picking single photos is a valid answer.
        if (it.values.any { granted -> granted }) viewModel.setAutoScan(true)
    }
    val requestPhotos = { photoPermission.launch(photoPermissions()) }
    SettingsContent(
        state,
        SettingsActions(
            onSeePlans = onSeePlans,
            onAutoScan = { enabled ->
                if (enabled && state.activity.photoAccess == PhotoAccess.NONE) requestPhotos() else viewModel.setAutoScan(enabled)
            },
            onAutoAnalyze = viewModel::setAutoAnalyze,
            onScanNow = viewModel::scanNow,
            onPhotoAccess = requestPhotos,
            onOpenAppSettings = { context.openAppSettings() },
            onReminders = viewModel::setReminders,
            onOpenNotificationSettings = { context.openNotificationSettings() },
            onSignIn = { activity?.let(viewModel::signIn) },
            onSignOut = viewModel::signOut,
            onSyncNow = viewModel::syncNow,
            onDeleteAll = viewModel::deleteAllData
        )
    )
}

private fun photoPermissions(): Array<String> = when {
    Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE ->
        arrayOf(Manifest.permission.READ_MEDIA_IMAGES, Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED)
    Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU -> arrayOf(Manifest.permission.READ_MEDIA_IMAGES)
    else -> arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE)
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun SettingsContent(state: SettingsUiState, actions: SettingsActions) {
    var showDeleteDialog by rememberSaveable { mutableStateOf(false) }
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
        TopAppBar(title = { Text(stringResource(R.string.settings_title)) })

        Section(R.string.settings_plan) {
            ActionRow(stringResource(R.string.settings_current_plan), tierName(state.tier), actions.onSeePlans)
        }
        ScanningSection(state, actions)
        RemindersSection(state, actions)
        SyncSection(state, actions)
        Section(R.string.settings_data) {
            ActionRow(
                stringResource(R.string.settings_delete),
                stringResource(
                    when (state.activity.deleteSucceeded) {
                        true -> R.string.settings_deleted
                        false -> R.string.settings_delete_failed
                        null -> R.string.settings_delete_text
                    }
                ),
                onClick = { showDeleteDialog = true },
                enabled = !state.activity.isDeleting,
                color = MaterialTheme.colorScheme.error
            )
        }
        Section(R.string.settings_about) {
            InfoRow(stringResource(R.string.settings_version), BuildConfig.VERSION_NAME)
        }
    }

    if (showDeleteDialog) {
        AlertDialog(
            onDismissRequest = { showDeleteDialog = false },
            title = { Text(stringResource(R.string.settings_delete_title)) },
            text = {
                Text(
                    stringResource(
                        if (state.account != null) R.string.settings_delete_message_sync else R.string.settings_delete_message
                    )
                )
            },
            confirmButton = {
                TextButton(onClick = {
                    showDeleteDialog = false
                    actions.onDeleteAll()
                }) { Text(stringResource(R.string.settings_delete_confirm), color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = {
                TextButton(onClick = { showDeleteDialog = false }) { Text(stringResource(R.string.cancel)) }
            }
        )
    }
}

@Composable
private fun ScanningSection(state: SettingsUiState, actions: SettingsActions) = Section(R.string.settings_scanning) {
    if (!state.tier.isAutoScanEnabled) {
        ActionRow(
            stringResource(R.string.settings_auto_scan), stringResource(R.string.settings_auto_scan_locked), actions.onSeePlans
        )
        return@Section
    }
    val access = state.activity.photoAccess
    val isOn = state.settings.autoScanEnabled
    SwitchRow(
        stringResource(R.string.settings_auto_scan),
        stringResource(
            when {
                isOn && access == PhotoAccess.NONE -> R.string.settings_auto_scan_denied
                isOn && access == PhotoAccess.PARTIAL -> R.string.settings_auto_scan_partial
                else -> R.string.settings_auto_scan_text
            }
        ),
        isOn, actions.onAutoScan
    )
    if (!isOn) return@Section
    when (access) {
        PhotoAccess.NONE -> ActionRow(stringResource(R.string.settings_open_system), null, actions.onOpenAppSettings)
        PhotoAccess.PARTIAL -> ActionRow(stringResource(R.string.settings_photo_access), null, actions.onPhotoAccess)
        PhotoAccess.FULL -> Unit
    }
    if (access != PhotoAccess.NONE) ActionRow(stringResource(R.string.settings_scan_now), null, actions.onScanNow)
    if (state.isAiAvailable) {
        SwitchRow(
            stringResource(R.string.settings_auto_analyze), stringResource(R.string.settings_auto_analyze_text),
            state.settings.autoAnalyzeEnabled, actions.onAutoAnalyze
        )
    }
}

@Composable
private fun RemindersSection(state: SettingsUiState, actions: SettingsActions) =
    Section(R.string.settings_reminders_section) {
        val isBlocked = state.settings.remindersEnabled && !state.activity.canNotify
        SwitchRow(
            stringResource(R.string.settings_reminders),
            stringResource(if (isBlocked) R.string.settings_reminders_blocked else R.string.settings_reminders_text),
            state.settings.remindersEnabled, actions.onReminders
        )
        if (isBlocked) ActionRow(stringResource(R.string.settings_open_system), null, actions.onOpenNotificationSettings)
    }

@Composable
private fun SyncSection(state: SettingsUiState, actions: SettingsActions) = Section(R.string.settings_sync) {
    val account = state.account
    when {
        !state.tier.isSyncEnabled ->
            ActionRow(stringResource(R.string.settings_sync), stringResource(R.string.settings_sync_locked), actions.onSeePlans)
        !state.isSignInAvailable && account == null ->
            InfoRow(stringResource(R.string.settings_sync_sign_in), stringResource(R.string.settings_sync_unavailable))
        account == null -> {
            val problem = when (val result = state.activity.signIn) {
                SignInResult.GoogleFailed -> stringResource(R.string.settings_sign_in_failed)
                SignInResult.NoAccount -> stringResource(R.string.settings_sign_in_no_account)
                is SignInResult.ServerFailed -> stringResource(result.reason.message)
                SignInResult.Cancelled, SignInResult.SignedIn, null -> null
            }
            ActionRow(
                stringResource(R.string.settings_sync_sign_in),
                problem ?: stringResource(R.string.settings_sync_sign_in_text),
                actions.onSignIn
            )
        }
        else -> {
            InfoRow(
                account.email?.let { stringResource(R.string.settings_sync_account, it) }
                    ?: stringResource(R.string.settings_sync_account_unnamed),
                null
            )
            val last = state.settings.lastSyncAt
            ActionRow(
                stringResource(R.string.settings_sync_now),
                when {
                    state.activity.isSyncing -> stringResource(R.string.settings_sync_running)
                    state.activity.syncFailure != null -> stringResource(state.activity.syncFailure.message)
                    last == null -> stringResource(R.string.settings_sync_never)
                    else -> stringResource(R.string.settings_sync_last, DateUtils.getRelativeTimeSpanString(last).toString())
                },
                actions.onSyncNow,
                enabled = !state.activity.isSyncing
            )
            ActionRow(stringResource(R.string.settings_sign_out), null, actions.onSignOut)
        }
    }
}

@Composable
private fun Section(title: Int, content: @Composable ColumnScope.() -> Unit) {
    Column(Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) {
        Text(
            stringResource(title),
            style = MaterialTheme.typography.titleSmall,
            color = MaterialTheme.colorScheme.primary,
            modifier = Modifier.padding(vertical = 8.dp).semantics { heading() }
        )
        Card(Modifier.fillMaxWidth(), content = content)
    }
}

@Composable
private fun InfoRow(title: String, text: String?, modifier: Modifier = Modifier, color: Color = Color.Unspecified) {
    ListItem(
        headlineContent = { Text(title, color = color) },
        supportingContent = text?.let { { Text(it) } },
        colors = ListItemDefaults.colors(containerColor = Color.Transparent),
        modifier = modifier
    )
}

@Composable
private fun ActionRow(
    title: String,
    text: String?,
    onClick: () -> Unit,
    enabled: Boolean = true,
    color: Color = Color.Unspecified
) = InfoRow(title, text, Modifier.clickable(enabled = enabled, role = Role.Button, onClick = onClick), color)

@Composable
private fun SwitchRow(title: String, text: String, checked: Boolean, onChange: (Boolean) -> Unit) {
    ListItem(
        headlineContent = { Text(title) },
        supportingContent = { Text(text) },
        // The whole row toggles, so the switch itself takes no input.
        trailingContent = { Switch(checked = checked, onCheckedChange = null) },
        colors = ListItemDefaults.colors(containerColor = Color.Transparent),
        modifier = Modifier.toggleable(value = checked, role = Role.Switch, onValueChange = onChange)
    )
}
