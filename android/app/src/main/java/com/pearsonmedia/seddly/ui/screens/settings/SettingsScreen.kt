package com.pearsonmedia.seddly.ui.screens.settings

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.os.Build
import android.provider.Settings
import android.text.format.DateUtils
import androidx.activity.compose.LocalActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.annotation.StringRes
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.fragment.app.FragmentActivity
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.pearsonmedia.seddly.BuildConfig
import com.pearsonmedia.seddly.R
import com.pearsonmedia.seddly.domain.SubscriptionTier
import com.pearsonmedia.seddly.service.auth.SignInResult
import com.pearsonmedia.seddly.service.capture.PhotoAccess
import com.pearsonmedia.seddly.ui.AppLinks
import com.pearsonmedia.seddly.ui.components.Page
import com.pearsonmedia.seddly.ui.components.Panel
import com.pearsonmedia.seddly.ui.components.PanelRow
import com.pearsonmedia.seddly.ui.components.PanelSwitchRow
import com.pearsonmedia.seddly.ui.components.Rule
import com.pearsonmedia.seddly.ui.components.SectionTitle
import com.pearsonmedia.seddly.ui.openAppSettings
import com.pearsonmedia.seddly.ui.openLink
import com.pearsonmedia.seddly.ui.openNotificationSettings
import com.pearsonmedia.seddly.ui.screens.paywall.tierName
import com.pearsonmedia.seddly.ui.startSafely
import com.pearsonmedia.seddly.ui.theme.SeddlyTheme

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
    val onAppLock: (Boolean) -> Unit = {},
    val onAddScreenLock: () -> Unit = {},
    val onExport: () -> Unit = {},
    val onAuditLog: () -> Unit = {},
    val onDeleteAll: () -> Unit = {},
    val onDeleteAccount: () -> Unit = {},
    val onOpenLink: (String) -> Unit = {}
)

@Composable
fun SettingsScreen(
    onSeePlans: () -> Unit,
    onAuditLog: () -> Unit,
    onExport: () -> Unit,
    viewModel: SettingsViewModel = hiltViewModel()
) {
    val state by viewModel.uiState.collectAsStateWithLifecycle()
    val activity: Activity? = LocalActivity.current
    val context = LocalContext.current
    val lockTitle = stringResource(R.string.lock_confirm)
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
            onAppLock = { enabled -> (activity as? FragmentActivity)?.let { viewModel.setAppLock(it, lockTitle, enabled) } },
            onAddScreenLock = { context.startSafely(Intent(Settings.ACTION_SECURITY_SETTINGS)) },
            onExport = onExport,
            onAuditLog = onAuditLog,
            onDeleteAll = viewModel::deleteAllData,
            onDeleteAccount = viewModel::deleteAccount,
            onOpenLink = { context.openLink(it) }
        )
    )
}

private fun photoPermissions(): Array<String> = when {
    Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE ->
        arrayOf(Manifest.permission.READ_MEDIA_IMAGES, Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED)
    Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU -> arrayOf(Manifest.permission.READ_MEDIA_IMAGES)
    else -> arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE)
}

@Composable
internal fun SettingsContent(state: SettingsUiState, actions: SettingsActions) {
    var confirming by rememberSaveable { mutableStateOf<Deletion?>(null) }
    Page(WindowInsets.safeDrawing.asPaddingValues(), spacing = Arrangement.spacedBy(24.dp)) {
        Text(
            stringResource(R.string.settings_title), style = MaterialTheme.typography.headlineMedium,
            modifier = Modifier.padding(top = 4.dp).semantics { heading() }
        )
        Section(R.string.settings_plan) {
            PanelRow(stringResource(R.string.settings_current_plan), tierName(state.tier), actions.onSeePlans)
        }
        ScanningSection(state, actions)
        RemindersSection(state, actions)
        SyncSection(state, actions)
        SecuritySection(state, actions)
        DataSection(state, actions) { confirming = it }
        Section(R.string.settings_about) {
            PanelRow(stringResource(R.string.settings_support), stringResource(R.string.settings_support_text), { actions.onOpenLink(AppLinks.SUPPORT) })
            Rule()
            PanelRow(stringResource(R.string.settings_privacy), onClick = { actions.onOpenLink(AppLinks.PRIVACY) })
            Rule()
            PanelRow(stringResource(R.string.settings_terms), onClick = { actions.onOpenLink(AppLinks.TERMS) })
            Rule()
            PanelRow(stringResource(R.string.settings_version), BuildConfig.VERSION_NAME)
        }
    }
    confirming?.let { deletion ->
        DeletionDialog(deletion, state, onDismiss = { confirming = null }) {
            confirming = null
            if (deletion == Deletion.ACCOUNT) actions.onDeleteAccount() else actions.onDeleteAll()
        }
    }
}

private enum class Deletion { PHONE, ACCOUNT }

@Composable
private fun SecuritySection(state: SettingsUiState, actions: SettingsActions) = Section(R.string.settings_security) {
    if (!state.activity.isLockAvailable && !state.settings.appLockEnabled) {
        PanelRow(stringResource(R.string.settings_lock), stringResource(R.string.settings_lock_unavailable), actions.onAddScreenLock)
        return@Section
    }
    PanelSwitchRow(
        stringResource(R.string.settings_lock), state.activity.lockProblem ?: stringResource(R.string.settings_lock_text),
        state.settings.appLockEnabled, actions.onAppLock
    )
}

@Composable
private fun DataSection(state: SettingsUiState, actions: SettingsActions, onDelete: (Deletion) -> Unit) = Section(R.string.settings_data) {
    val activity = state.activity
    val red = MaterialTheme.colorScheme.error
    PanelRow(stringResource(R.string.export_title), stringResource(R.string.settings_export_text), actions.onExport)
    Rule()
    PanelRow(stringResource(R.string.audit_title), stringResource(R.string.settings_audit_text), actions.onAuditLog)
    Rule()
    PanelRow(
        stringResource(R.string.settings_delete),
        stringResource(
            when {
                activity.isDeleting -> R.string.settings_deleting
                activity.isWipeIncomplete -> R.string.settings_delete_failed
                else -> R.string.settings_delete_text
            }
        ),
        { onDelete(Deletion.PHONE) }, enabled = !activity.isDeleting, actionColor = red
    )
    if (state.hasServerData) {
        Rule()
        PanelRow(
            stringResource(R.string.settings_delete_account),
            activity.accountFailure?.let { stringResource(R.string.settings_delete_account_failed, stringResource(it.message)) }
                ?: stringResource(R.string.settings_delete_account_text),
            { onDelete(Deletion.ACCOUNT) }, enabled = !activity.isDeleting, actionColor = red
        )
    }
}

@Composable
private fun DeletionDialog(deletion: Deletion, state: SettingsUiState, onDismiss: () -> Unit, onConfirm: () -> Unit) {
    val isAccount = deletion == Deletion.ACCOUNT
    val isPaying = state.tier != SubscriptionTier.FREE
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(if (isAccount) R.string.settings_delete_account_title else R.string.settings_delete_title)) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(
                    stringResource(
                        when {
                            isAccount -> R.string.settings_delete_account_message
                            state.account != null -> R.string.settings_delete_message_sync
                            else -> R.string.settings_delete_message
                        }
                    )
                )
                if (isAccount && isPaying) Text(stringResource(R.string.settings_delete_account_subscription))
            }
        },
        confirmButton = {
            TextButton(onClick = onConfirm) {
                Text(
                    stringResource(if (isAccount) R.string.settings_delete_account else R.string.settings_delete_confirm),
                    color = MaterialTheme.colorScheme.error
                )
            }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.cancel)) } }
    )
}

@Composable
private fun ScanningSection(state: SettingsUiState, actions: SettingsActions) = Section(R.string.settings_scanning) {
    if (!state.tier.isAutoScanEnabled) {
        PanelRow(
            stringResource(R.string.settings_auto_scan), stringResource(R.string.settings_auto_scan_locked), actions.onSeePlans
        )
        return@Section
    }
    val access = state.activity.photoAccess
    val isOn = state.settings.autoScanEnabled
    PanelSwitchRow(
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
    Rule()
    when (access) {
        PhotoAccess.NONE -> PanelRow(stringResource(R.string.settings_open_system), null, actions.onOpenAppSettings)
        PhotoAccess.PARTIAL -> {
            PanelRow(stringResource(R.string.settings_photo_access), null, actions.onPhotoAccess)
            Rule()
        }
        PhotoAccess.FULL -> Unit
    }
    if (access != PhotoAccess.NONE) PanelRow(stringResource(R.string.settings_scan_now), null, actions.onScanNow, actionColor = SeddlyTheme.colors.accentText)
    if (state.isAiAvailable) {
        Rule()
        PanelSwitchRow(
            stringResource(R.string.settings_auto_analyze), stringResource(R.string.settings_auto_analyze_text),
            state.settings.autoAnalyzeEnabled, actions.onAutoAnalyze
        )
    }
}

@Composable
private fun RemindersSection(state: SettingsUiState, actions: SettingsActions) =
    Section(R.string.settings_reminders_section) {
        val isBlocked = state.settings.remindersEnabled && !state.activity.canNotify
        PanelSwitchRow(
            stringResource(R.string.settings_reminders),
            stringResource(if (isBlocked) R.string.settings_reminders_blocked else R.string.settings_reminders_text),
            state.settings.remindersEnabled, actions.onReminders
        )
        if (isBlocked) {
            Rule()
            PanelRow(stringResource(R.string.settings_open_system), null, actions.onOpenNotificationSettings)
        }
    }

@Composable
private fun SyncSection(state: SettingsUiState, actions: SettingsActions) = Section(R.string.settings_sync) {
    val account = state.account
    when {
        !state.tier.isSyncEnabled ->
            PanelRow(stringResource(R.string.settings_sync), stringResource(R.string.settings_sync_locked), actions.onSeePlans)
        !state.isSignInAvailable && account == null ->
            PanelRow(stringResource(R.string.settings_sync_sign_in), stringResource(R.string.settings_sync_unavailable))
        account == null -> {
            val problem = when (val result = state.activity.signIn) {
                SignInResult.GoogleFailed -> stringResource(R.string.settings_sign_in_failed)
                SignInResult.NoAccount -> stringResource(R.string.settings_sign_in_no_account)
                is SignInResult.ServerFailed -> stringResource(result.reason.message)
                SignInResult.Cancelled, SignInResult.SignedIn, null -> null
            }
            PanelRow(
                stringResource(R.string.settings_sync_sign_in),
                problem ?: stringResource(R.string.settings_sync_sign_in_text),
                actions.onSignIn,
                actionColor = SeddlyTheme.colors.accentText
            )
        }
        else -> {
            PanelRow(
                account.email?.let { stringResource(R.string.settings_sync_account, it) }
                    ?: stringResource(R.string.settings_sync_account_unnamed),
                null
            )
            Rule()
            val last = state.settings.lastSyncAt
            PanelRow(
                stringResource(R.string.settings_sync_now),
                when {
                    state.activity.isSyncing -> stringResource(R.string.settings_sync_running)
                    state.activity.syncFailure != null -> stringResource(state.activity.syncFailure.message)
                    last == null -> stringResource(R.string.settings_sync_never)
                    else -> stringResource(R.string.settings_sync_last, DateUtils.getRelativeTimeSpanString(last).toString())
                },
                actions.onSyncNow,
                enabled = !state.activity.isSyncing,
                actionColor = SeddlyTheme.colors.accentText
            )
            Rule()
            PanelRow(stringResource(R.string.settings_sign_out), null, actions.onSignOut, actionColor = SeddlyTheme.colors.accentText)
        }
    }
}

@Composable
private fun Section(@StringRes title: Int, content: @Composable ColumnScope.() -> Unit) =
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        SectionTitle(title)
        Panel(content = content)
    }
