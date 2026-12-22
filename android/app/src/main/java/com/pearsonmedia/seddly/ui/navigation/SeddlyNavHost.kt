package com.pearsonmedia.seddly.ui.navigation

import android.Manifest
import android.net.Uri
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.annotation.StringRes
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ListAlt
import androidx.compose.material.icons.filled.People
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.NavigationRail
import androidx.compose.material3.NavigationRailItem
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarDuration
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.SnackbarResult
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.navigation.NavController
import androidx.navigation.NavType
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.currentBackStackEntryAsState
import androidx.navigation.compose.rememberNavController
import androidx.navigation.navArgument
import com.pearsonmedia.seddly.R
import com.pearsonmedia.seddly.service.HapticsService
import com.pearsonmedia.seddly.ui.AppViewModel
import com.pearsonmedia.seddly.ui.UserMessage
import com.pearsonmedia.seddly.ui.components.Rule
import com.pearsonmedia.seddly.ui.screens.audit.AuditLogScreen
import com.pearsonmedia.seddly.ui.screens.capture.CaptureReviewScreen
import com.pearsonmedia.seddly.ui.screens.capture.CaptureReviewViewModel
import com.pearsonmedia.seddly.ui.screens.detail.CommitmentDetailScreen
import com.pearsonmedia.seddly.ui.screens.detail.CommitmentDetailViewModel
import com.pearsonmedia.seddly.ui.screens.detail.EditCommitmentScreen
import com.pearsonmedia.seddly.ui.screens.dispute.DisputeSummaryScreen
import com.pearsonmedia.seddly.ui.screens.export.ExportScreen
import com.pearsonmedia.seddly.ui.screens.ledger.LedgerScreen
import com.pearsonmedia.seddly.ui.screens.letter.LetterScreen
import com.pearsonmedia.seddly.ui.screens.manual.ManualEntryScreen
import com.pearsonmedia.seddly.ui.screens.paywall.PaywallScreen
import com.pearsonmedia.seddly.ui.screens.people.PeopleScreen
import com.pearsonmedia.seddly.ui.screens.people.PersonScreen
import com.pearsonmedia.seddly.ui.screens.people.PersonViewModel
import com.pearsonmedia.seddly.ui.screens.review.ReviewQueueScreen
import com.pearsonmedia.seddly.ui.screens.settings.SettingsScreen
import com.pearsonmedia.seddly.ui.theme.SeddlyTheme
import kotlinx.coroutines.flow.collectLatest

private object Routes {
    const val LEDGER = "ledger"
    const val PEOPLE = "people"
    const val SETTINGS = "settings"
    const val DETAIL = "commitment/{${CommitmentDetailViewModel.ARG_ID}}"
    const val EDIT = "commitment/{${CommitmentDetailViewModel.ARG_ID}}/edit"
    const val PERSON = "person/{${PersonViewModel.ARG_ID}}"
    const val DISPUTE = "person/{${PersonViewModel.ARG_ID}}/dispute"
    const val LETTER = "person/{${PersonViewModel.ARG_ID}}/letter"
    const val MANUAL = "manual_entry"
    const val CAPTURE = "capture?${CaptureReviewViewModel.ARG_URI}={${CaptureReviewViewModel.ARG_URI}}" +
        "&${CaptureReviewViewModel.ARG_QUEUE_ID}={${CaptureReviewViewModel.ARG_QUEUE_ID}}"
    const val REVIEW = "review"
    const val PAYWALL = "paywall"
    const val AUDIT = "audit"
    const val EXPORT = "export"

    fun detail(id: String) = "commitment/$id"
    fun person(id: String) = "person/$id"
    fun image(uri: Uri) = "capture?${CaptureReviewViewModel.ARG_URI}=${Uri.encode(uri.toString())}"
    fun queueItem(id: String) = "capture?${CaptureReviewViewModel.ARG_QUEUE_ID}=$id"
}

internal enum class Tab(val route: String, @param:StringRes val label: Int, val icon: ImageVector) {
    LEDGER(Routes.LEDGER, R.string.tab_ledger, Icons.AutoMirrored.Filled.ListAlt),
    PEOPLE(Routes.PEOPLE, R.string.tab_people, Icons.Default.People),
    SETTINGS(Routes.SETTINGS, R.string.settings_title, Icons.Default.Settings)
}

private const val FADE_MS = 180

@Composable
fun SeddlyNavHost(launchTarget: LaunchTarget?, onLaunchTargetHandled: () -> Unit, viewModel: AppViewModel) {
    val nav = rememberNavController()
    val snackbar = remember { SnackbarHostState() }
    val openPaywall = { nav.open(Routes.PAYWALL) }
    val back: () -> Unit = { nav.popBackStack() }
    val showPrompt by viewModel.showReminderPrompt.collectAsStateWithLifecycle()
    val pickImage = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        uri?.let { nav.navigate(Routes.image(it)) }
    }

    LaunchedEffect(launchTarget) {
        when (launchTarget) {
            null -> return@LaunchedEffect
            is LaunchTarget.Commitment -> {
                val id = viewModel.resolveCommitment(launchTarget.idOrPrefix)
                if (id != null) nav.open(Routes.detail(id)) else viewModel.show(UserMessage { it.getString(R.string.link_not_found) })
            }
            is LaunchTarget.SharedImage -> nav.navigate(Routes.image(launchTarget.uri))
            LaunchTarget.Ledger -> nav.popBackStack(Routes.LEDGER, inclusive = false)
            LaunchTarget.Review -> nav.open(Routes.REVIEW)
            LaunchTarget.Subscription -> openPaywall()
        }
        onLaunchTargetHandled()
    }

    Messages(viewModel, snackbar)

    if (showPrompt) ReminderPrompt(viewModel::onReminderPromptAnswered)

    val entry by nav.currentBackStackEntryAsState()
    val tab = Tab.entries.find { it.route == entry?.destination?.route }
    val isWide = LocalWindowInfo.current.containerDpSize.width >= 600.dp
    Row {
        if (tab != null && isWide) SideTabs(tab, nav::openTab)
        Scaffold(
            snackbarHost = {
                SnackbarHost(
                    snackbar,
                    Modifier.windowInsetsPadding(
                        if (tab != null && !isWide) WindowInsets(0) else WindowInsets.safeDrawing.only(WindowInsetsSides.Bottom)
                    )
                )
            },
            // Each screen keeps clear of the system bars itself, so lists can scroll behind them.
            contentWindowInsets = WindowInsets(0),
            bottomBar = { if (tab != null && !isWide) BottomTabs(tab, nav::openTab) }
        ) { padding ->
            NavHost(
                navController = nav,
                startDestination = Routes.LEDGER,
                enterTransition = { fadeIn(tween(FADE_MS)) },
                exitTransition = { fadeOut(tween(FADE_MS)) },
                modifier = Modifier.padding(padding).consumeWindowInsets(padding)
            ) {
                composable(Routes.LEDGER) {
                    LedgerScreen(
                        onCommitmentClick = { nav.navigate(Routes.detail(it)) },
                        onAddManualClick = { nav.open(Routes.MANUAL) },
                        onImportClick = { pickImage.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)) },
                        onReviewClick = { nav.open(Routes.REVIEW) },
                        onSeePlans = openPaywall
                    )
                }
                composable(Routes.PEOPLE) { PeopleScreen(onOpen = { nav.navigate(Routes.person(it)) }) }
                composable(Routes.SETTINGS) {
                    SettingsScreen(
                        onSeePlans = openPaywall,
                        onAuditLog = { nav.open(Routes.AUDIT) },
                        onExport = { nav.open(Routes.EXPORT) }
                    )
                }
                composable(Routes.DETAIL) {
                    CommitmentDetailScreen(
                        onBack = back,
                        onEdit = { nav.open("${Routes.detail(it)}/edit") },
                        onOpenPerson = { nav.navigate(Routes.person(it)) },
                        onSeePlans = openPaywall
                    )
                }
                composable(Routes.EDIT) {
                    EditCommitmentScreen(onClose = { deadlineChanged ->
                        back()
                        if (deadlineChanged) viewModel.onDeadlineSaved()
                    })
                }
                composable(Routes.PERSON) {
                    PersonScreen(
                        onBack = back,
                        onOpenCommitment = { nav.navigate(Routes.detail(it)) },
                        onDispute = { nav.open("${Routes.person(it)}/dispute") },
                        onLetter = { nav.open("${Routes.person(it)}/letter") },
                        onSeePlans = openPaywall
                    )
                }
                composable(Routes.DISPUTE) { DisputeSummaryScreen(onBack = back, onSeePlans = openPaywall) }
                composable(Routes.LETTER) { LetterScreen(onBack = back, onSeePlans = openPaywall) }
                composable(Routes.AUDIT) { AuditLogScreen(onBack = back) }
                composable(Routes.EXPORT) { ExportScreen(onBack = back) }
                composable(Routes.MANUAL) {
                    ManualEntryScreen(
                        onBack = back,
                        onSaved = { hasDeadline ->
                            back()
                            if (hasDeadline) viewModel.onDeadlineSaved()
                        },
                        onSeePlans = openPaywall
                    )
                }
                composable(
                    Routes.CAPTURE,
                    arguments = listOf(CaptureReviewViewModel.ARG_URI, CaptureReviewViewModel.ARG_QUEUE_ID).map {
                        navArgument(it) {
                            type = NavType.StringType
                            nullable = true
                        }
                    }
                ) {
                    CaptureReviewScreen(
                        onClose = back,
                        onSaved = { hasDeadline ->
                            back()
                            if (hasDeadline) viewModel.onDeadlineSaved()
                        },
                        onSeePlans = openPaywall
                    )
                }
                composable(Routes.REVIEW) {
                    ReviewQueueScreen(
                        onBack = back,
                        onReviewScreenshot = { nav.navigate(Routes.queueItem(it)) },
                        onOpenCommitment = { nav.navigate(Routes.detail(it)) },
                        onSeePlans = openPaywall
                    )
                }
                composable(Routes.PAYWALL) { PaywallScreen(onClose = back) }
            }
        }
    }
}

/** Shows confirmations. The newest one replaces the one still showing. */
@Composable
internal fun Messages(viewModel: AppViewModel, snackbar: SnackbarHostState) {
    val resources = LocalResources.current
    LaunchedEffect(Unit) {
        viewModel.messages.collectLatest { message ->
            val result = snackbar.showSnackbar(
                message.text(resources),
                actionLabel = if (message.undo != null) resources.getString(R.string.undo) else null,
                duration = if (message.undo != null) SnackbarDuration.Long else SnackbarDuration.Short
            )
            if (result == SnackbarResult.ActionPerformed) viewModel.undo(message)
        }
    }
}

/** A second tap on the same button must not open a second copy. */
private fun NavController.open(route: String) = navigate(route) { launchSingleTop = true }

private fun NavController.openTab(tab: Tab) = navigate(tab.route) {
    popUpTo(Routes.LEDGER) { saveState = true }
    launchSingleTop = true
    restoreState = true
}

@Composable
internal fun BottomTabs(current: Tab, onOpen: (Tab) -> Unit) {
    val view = LocalView.current
    Column {
        Rule()
        NavigationBar(containerColor = SeddlyTheme.colors.paper, tonalElevation = 0.dp) {
            Tab.entries.forEach { tab ->
                NavigationBarItem(
                    selected = tab == current,
                    onClick = {
                        HapticsService.select(view)
                        onOpen(tab)
                    },
                    icon = { Icon(tab.icon, contentDescription = null) },
                    label = { Text(stringResource(tab.label)) }
                )
            }
        }
    }
}

@Composable
internal fun SideTabs(current: Tab, onOpen: (Tab) -> Unit) {
    val view = LocalView.current
    NavigationRail(containerColor = SeddlyTheme.colors.paper) {
        Tab.entries.forEach { tab ->
            NavigationRailItem(
                selected = tab == current,
                onClick = {
                    HapticsService.select(view)
                    onOpen(tab)
                },
                icon = { Icon(tab.icon, contentDescription = null) },
                label = { Text(stringResource(tab.label)) },
                modifier = Modifier.padding(vertical = 4.dp)
            )
        }
    }
}

/** Explains reminders before Android's own permission question, which can only be asked twice. */
@Composable
private fun ReminderPrompt(onAnswered: () -> Unit) {
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { onAnswered() }
    AlertDialog(
        onDismissRequest = onAnswered,
        title = { Text(stringResource(R.string.reminder_prompt_title)) },
        text = { Text(stringResource(R.string.reminder_prompt_text)) },
        confirmButton = {
            TextButton(onClick = {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    permission.launch(Manifest.permission.POST_NOTIFICATIONS)
                } else {
                    onAnswered()
                }
            }) { Text(stringResource(R.string.reminder_prompt_confirm)) }
        },
        dismissButton = { TextButton(onClick = onAnswered) { Text(stringResource(R.string.not_now)) } }
    )
}
