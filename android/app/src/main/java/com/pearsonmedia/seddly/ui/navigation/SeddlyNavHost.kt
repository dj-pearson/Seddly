package com.pearsonmedia.seddly.ui.navigation

import android.Manifest
import android.net.Uri
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.TextButton
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.res.stringResource
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.pearsonmedia.seddly.R
import com.pearsonmedia.seddly.ui.AppViewModel
import com.pearsonmedia.seddly.ui.screens.capture.CaptureReviewScreen
import com.pearsonmedia.seddly.ui.screens.capture.CaptureReviewViewModel
import com.pearsonmedia.seddly.ui.screens.paywall.PaywallScreen
import com.pearsonmedia.seddly.ui.screens.review.ReviewQueueScreen
import com.pearsonmedia.seddly.ui.theme.SeddlyColors
import kotlinx.coroutines.launch
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.clickable
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ListAlt
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.pearsonmedia.seddly.service.HapticsService
import com.pearsonmedia.seddly.ui.theme.SeddlyPremium
import androidx.navigation.NavDestination.Companion.hierarchy
import androidx.navigation.NavType
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.Spring
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.slideOutVertically
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.currentBackStackEntryAsState
import androidx.navigation.compose.rememberNavController
import androidx.navigation.navArgument
import com.pearsonmedia.seddly.ui.screens.detail.CommitmentDetailScreen
import com.pearsonmedia.seddly.ui.screens.ledger.LedgerScreen
import com.pearsonmedia.seddly.ui.screens.manual.ManualEntryScreen
import com.pearsonmedia.seddly.ui.screens.settings.SettingsScreen

/**
 * Floating bottom navigation with rounded 24dp surface, accent-tinted shadow,
 * and gradient selection pill (US-143). Replaces the default NavigationBar.
 */
@Composable
private fun FloatingBottomNav(
    items: List<Screen>,
    currentRoute: String?,
    onNavigate: (Screen) -> Unit
) {
    val view = LocalView.current
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .navigationBarsPadding()
            .padding(horizontal = 16.dp, vertical = 12.dp)
            .shadow(
                elevation = 12.dp,
                shape = RoundedCornerShape(24.dp),
                ambientColor = Color.Black.copy(alpha = 0.08f),
                spotColor = SeddlyColors.Primary.copy(alpha = 0.25f)
            )
            .clip(RoundedCornerShape(24.dp))
            .background(MaterialTheme.colorScheme.surface.copy(alpha = 0.96f))
            .padding(6.dp),
        horizontalArrangement = Arrangement.SpaceEvenly,
        verticalAlignment = Alignment.CenterVertically
    ) {
        items.forEach { screen ->
            val selected = currentRoute == screen.route
            Row(
                modifier = Modifier
                    .clip(RoundedCornerShape(50))
                    .then(
                        if (selected) Modifier.background(SeddlyPremium.Gradients.hero)
                        else Modifier
                    )
                    .clickable {
                        HapticsService.select(view)
                        onNavigate(screen)
                    }
                    .padding(horizontal = 18.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Icon(
                    imageVector = screen.icon!!,
                    contentDescription = screen.title,
                    tint = if (selected) Color.White else MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.size(22.dp)
                )
                if (selected) {
                    Text(
                        text = screen.title,
                        color = Color.White,
                        fontSize = 13.sp,
                        fontWeight = FontWeight.SemiBold,
                        modifier = Modifier.padding(start = 8.dp)
                    )
                }
            }
        }
    }
}

sealed class Screen(val route: String, val title: String, val icon: ImageVector?) {
    data object Ledger : Screen("ledger", "Ledger", Icons.AutoMirrored.Filled.ListAlt)
    data object Settings : Screen("settings", "Settings", Icons.Default.Settings)
    data object CommitmentDetail : Screen("commitment/{commitmentId}", "Detail", null) {
        fun createRoute(id: String) = "commitment/$id"
    }
    data object ManualEntry : Screen("manual_entry", "Add Commitment", null)
    data object Capture : Screen(
        "capture?${CaptureReviewViewModel.ARG_URI}={${CaptureReviewViewModel.ARG_URI}}" +
            "&${CaptureReviewViewModel.ARG_QUEUE_ID}={${CaptureReviewViewModel.ARG_QUEUE_ID}}",
        "Review Screenshot", null
    ) {
        fun forImage(uri: Uri) = "capture?${CaptureReviewViewModel.ARG_URI}=${Uri.encode(uri.toString())}"
        fun forQueueItem(id: String) = "capture?${CaptureReviewViewModel.ARG_QUEUE_ID}=$id"
    }
    data object ReviewQueue : Screen("review", "To Review", null)
    data object Paywall : Screen("paywall", "Plans", null)
}

private val bottomNavItems = listOf(Screen.Ledger, Screen.Settings)

@Composable
fun SeddlyNavHost(
    launchTarget: LaunchTarget?,
    onLaunchTargetHandled: () -> Unit,
    viewModel: AppViewModel = hiltViewModel()
) {
    val navController = rememberNavController()
    val snackbar = remember { SnackbarHostState() }
    val notFound = stringResource(R.string.link_not_found)
    val openPaywall = { navController.navigate(Screen.Paywall.route) { launchSingleTop = true } }
    val showPrompt by viewModel.showReminderPrompt.collectAsStateWithLifecycle()
    val scope = rememberCoroutineScope()

    val pickImage = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        uri?.let { navController.navigate(Screen.Capture.forImage(it)) }
    }

    LaunchedEffect(launchTarget) {
        when (launchTarget) {
            null -> return@LaunchedEffect
            is LaunchTarget.Commitment -> {
                val id = viewModel.resolveCommitment(launchTarget.idOrPrefix)
                if (id != null) navController.navigate(Screen.CommitmentDetail.createRoute(id)) { launchSingleTop = true }
                // Clearing the target cancels this effect, so the message needs its own job.
                else scope.launch { snackbar.showSnackbar(notFound) }
            }
            is LaunchTarget.SharedImage -> navController.navigate(Screen.Capture.forImage(launchTarget.uri))
            LaunchTarget.Ledger -> navController.popBackStack(Screen.Ledger.route, inclusive = false)
            LaunchTarget.Review -> navController.navigate(Screen.ReviewQueue.route) { launchSingleTop = true }
            LaunchTarget.Subscription -> openPaywall()
        }
        onLaunchTargetHandled()
    }

    if (showPrompt) ReminderPrompt(viewModel::onReminderPromptAnswered)

    Scaffold(
        snackbarHost = { SnackbarHost(snackbar) },
        // Each screen has its own bar, which handles the status bar inset.
        contentWindowInsets = WindowInsets.navigationBars,
        bottomBar = {
            val navBackStackEntry by navController.currentBackStackEntryAsState()
            val currentDestination = navBackStackEntry?.destination

            // Only show bottom bar on top-level screens
            val showBottomBar = bottomNavItems.any { screen ->
                currentDestination?.hierarchy?.any { it.route == screen.route } == true
            }

            if (showBottomBar) {
                FloatingBottomNav(
                    items = bottomNavItems,
                    currentRoute = currentDestination?.route,
                    onNavigate = { screen ->
                        navController.navigate(screen.route) {
                            popUpTo(Screen.Ledger.route) { saveState = true }
                            launchSingleTop = true
                            restoreState = true
                        }
                    }
                )
            }
        }
    ) { innerPadding ->
        NavHost(
            navController = navController,
            startDestination = Screen.Ledger.route,
            modifier = Modifier.padding(innerPadding).consumeWindowInsets(innerPadding)
        ) {
            // Expressive motion spring (US-144) — matches iOS SeddlyMotion.smooth.
            val smoothSpring = spring<Float>(
                stiffness = Spring.StiffnessMediumLow,
                dampingRatio = 0.82f
            )
            val smoothOffsetSpring = spring<androidx.compose.ui.unit.IntOffset>(
                stiffness = Spring.StiffnessMediumLow,
                dampingRatio = 0.82f
            )

            composable(Screen.Ledger.route) {
                LedgerScreen(
                    onCommitmentClick = { id ->
                        navController.navigate(Screen.CommitmentDetail.createRoute(id))
                    },
                    onAddManualClick = {
                        navController.navigate(Screen.ManualEntry.route)
                    },
                    onImportClick = {
                        pickImage.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
                    },
                    onReviewClick = { navController.navigate(Screen.ReviewQueue.route) }
                )
            }

            composable(
                Screen.Settings.route,
                enterTransition = {
                    slideInHorizontally(smoothOffsetSpring) { it / 3 } + fadeIn(smoothSpring)
                },
                exitTransition = {
                    slideOutHorizontally(smoothOffsetSpring) { -it / 3 } + fadeOut(smoothSpring)
                }
            ) {
                SettingsScreen(onSeePlans = openPaywall)
            }

            composable(
                route = Screen.CommitmentDetail.route,
                arguments = listOf(navArgument("commitmentId") { type = NavType.StringType }),
                enterTransition = {
                    slideInVertically(smoothOffsetSpring) { it / 4 } + fadeIn(smoothSpring)
                },
                exitTransition = {
                    fadeOut(smoothSpring)
                },
                popExitTransition = {
                    slideOutVertically(smoothOffsetSpring) { it / 4 } + fadeOut(smoothSpring)
                }
            ) {
                CommitmentDetailScreen(
                    onBack = { navController.popBackStack() },
                    onDeadlineSet = viewModel::onDeadlineSaved
                )
            }

            composable(
                Screen.ManualEntry.route,
                enterTransition = {
                    slideInVertically(smoothOffsetSpring) { it } + fadeIn(smoothSpring)
                },
                popExitTransition = {
                    slideOutVertically(smoothOffsetSpring) { it } + fadeOut(smoothSpring)
                }
            ) {
                ManualEntryScreen(
                    onBack = { navController.popBackStack() },
                    onSaved = { hasDeadline ->
                        navController.popBackStack()
                        if (hasDeadline) viewModel.onDeadlineSaved()
                    },
                    onSeePlans = openPaywall
                )
            }

            composable(
                Screen.Capture.route,
                arguments = listOf(CaptureReviewViewModel.ARG_URI, CaptureReviewViewModel.ARG_QUEUE_ID).map {
                    navArgument(it) {
                        type = NavType.StringType
                        nullable = true
                    }
                }
            ) {
                CaptureReviewScreen(
                    onClose = { navController.popBackStack() },
                    onSaved = { hasDeadline ->
                        navController.popBackStack()
                        if (hasDeadline) viewModel.onDeadlineSaved()
                    },
                    onSeePlans = openPaywall
                )
            }

            composable(Screen.ReviewQueue.route) {
                ReviewQueueScreen(
                    onBack = { navController.popBackStack() },
                    onReviewScreenshot = { navController.navigate(Screen.Capture.forQueueItem(it)) },
                    onOpenCommitment = { navController.navigate(Screen.CommitmentDetail.createRoute(it)) },
                    onSeePlans = openPaywall
                )
            }

            composable(Screen.Paywall.route) {
                PaywallScreen(onClose = { navController.popBackStack() })
            }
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
