package com.pearsonmedia.seddly.ui.screens.onboarding

import androidx.annotation.StringRes
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.PagerState
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.EventAvailable
import androidx.compose.material.icons.filled.Image
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.NotificationsNone
import androidx.compose.material.icons.filled.PhoneAndroid
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.pearsonmedia.seddly.R
import com.pearsonmedia.seddly.data.local.entity.CommitmentEntity
import com.pearsonmedia.seddly.data.local.entity.CommitmentStatus
import com.pearsonmedia.seddly.domain.DeadlineRules
import com.pearsonmedia.seddly.ui.components.CommitmentRowContent
import com.pearsonmedia.seddly.ui.components.Panel
import com.pearsonmedia.seddly.ui.components.PrimaryButton
import com.pearsonmedia.seddly.ui.components.Rule
import com.pearsonmedia.seddly.ui.theme.SeddlyTheme
import kotlinx.coroutines.launch
import java.time.LocalDate

private const val PAGES = 3

/** Shown until it was finished or skipped once. Asks for no permission: each is asked for where it is needed. */
@Composable
fun OnboardingScreen(snackbar: SnackbarHostState, onDone: () -> Unit) =
    OnboardingContent(rememberPagerState { PAGES }, snackbar, onDone)

@Composable
internal fun OnboardingContent(pager: PagerState, snackbar: SnackbarHostState, onDone: () -> Unit) {
    val scope = rememberCoroutineScope()
    val isLast = pager.currentPage == PAGES - 1
    Scaffold(contentWindowInsets = WindowInsets.safeDrawing, snackbarHost = { SnackbarHost(snackbar) }) { padding ->
        Column(Modifier.fillMaxSize().padding(padding), horizontalAlignment = Alignment.CenterHorizontally) {
            Row(Modifier.fillMaxWidth().heightIn(min = 56.dp).padding(horizontal = 8.dp), horizontalArrangement = Arrangement.End) {
                if (!isLast) TextButton(onClick = onDone) { Text(stringResource(R.string.onboarding_skip)) }
            }
            HorizontalPager(pager, Modifier.weight(1f).fillMaxWidth()) { page ->
                Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    Column(
                        Modifier.verticalScroll(rememberScrollState()).widthIn(max = 480.dp).fillMaxWidth().padding(horizontal = 24.dp, vertical = 8.dp),
                        verticalArrangement = Arrangement.spacedBy(20.dp)
                    ) {
                        when (page) {
                            0 -> Welcome()
                            1 -> HowItWorks()
                            else -> Privacy()
                        }
                    }
                }
            }
            Column(
                Modifier.widthIn(max = 480.dp).fillMaxWidth().padding(horizontal = 24.dp, vertical = 16.dp),
                horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(20.dp)
            ) {
                Dots(pager.currentPage)
                PrimaryButton(
                    stringResource(if (isLast) R.string.onboarding_start else R.string.onboarding_next),
                    { if (isLast) onDone() else scope.launch { pager.animateScrollToPage(pager.currentPage + 1) } },
                    Modifier.fillMaxWidth()
                )
            }
        }
    }
}

@Composable
private fun Dots(current: Int) {
    val label = stringResource(R.string.page_of, current + 1, PAGES)
    Row(Modifier.semantics { contentDescription = label }, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        repeat(PAGES) {
            Box(
                Modifier.size(width = if (it == current) 24.dp else 8.dp, height = 8.dp)
                    .background(if (it == current) SeddlyTheme.colors.accentText else SeddlyTheme.colors.rule, CircleShape)
            )
        }
    }
}

@Composable
private fun Title(@StringRes text: Int) =
    Text(stringResource(text), style = MaterialTheme.typography.headlineLarge, modifier = Modifier.semantics { heading() })

@Composable
private fun ColumnScope.Welcome() {
    val resources = LocalResources.current
    val example = remember(resources) {
        val today = LocalDate.now()
        fun row(id: String, name: Int, summary: Int, status: CommitmentStatus, inDays: Long, amount: Double?) = CommitmentEntity(
            id = id, entityName = resources.getString(name), summary = resources.getString(summary), fullText = "",
            status = status.value, deadline = DeadlineRules.toMillis(today.plusDays(inDays)), dollarAmount = amount
        )
        listOf(
            row("a", R.string.example_landlord, R.string.example_landlord_promise, CommitmentStatus.OVERDUE, -2, null),
            row("b", R.string.example_client, R.string.example_client_promise, CommitmentStatus.PENDING, 3, 1800.0)
        )
    }
    val description = stringResource(R.string.example_description)
    Column(
        Modifier.clearAndSetSemantics { contentDescription = description }, verticalArrangement = Arrangement.spacedBy(8.dp)
    ) {
        Text(stringResource(R.string.example), style = MaterialTheme.typography.labelMedium, color = SeddlyTheme.colors.muted)
        Panel {
            example.forEachIndexed { index, commitment ->
                if (index > 0) Rule()
                CommitmentRowContent(commitment, Modifier.padding(horizontal = 16.dp))
            }
        }
    }
    Title(R.string.onboarding_welcome_title)
    Text(stringResource(R.string.onboarding_welcome_text), style = MaterialTheme.typography.bodyLarge, color = SeddlyTheme.colors.muted)
}

@Composable
private fun ColumnScope.HowItWorks() {
    Title(R.string.onboarding_how_title)
    Point(Icons.Default.Image, R.string.onboarding_how_capture_title, R.string.onboarding_how_capture_text)
    Point(Icons.Default.EventAvailable, R.string.onboarding_how_check_title, R.string.onboarding_how_check_text)
    Point(Icons.Default.NotificationsNone, R.string.onboarding_how_remind_title, R.string.onboarding_how_remind_text)
}

@Composable
private fun ColumnScope.Privacy() {
    Title(R.string.onboarding_privacy_title)
    Point(Icons.Default.PhoneAndroid, R.string.onboarding_privacy_device_title, R.string.onboarding_privacy_device_text)
    Point(Icons.Default.AutoAwesome, R.string.onboarding_privacy_ai_title, R.string.onboarding_privacy_ai_text)
    Point(Icons.Default.Info, R.string.onboarding_privacy_google_title, R.string.onboarding_privacy_google_text)
}

@Composable
private fun Point(icon: ImageVector, @StringRes title: Int, @StringRes text: Int) = Row(Modifier.fillMaxWidth()) {
    Box(Modifier.size(44.dp).background(SeddlyTheme.colors.accentWash, MaterialTheme.shapes.medium), contentAlignment = Alignment.Center) {
        Icon(icon, contentDescription = null, tint = SeddlyTheme.colors.accentText)
    }
    Column(Modifier.padding(start = 16.dp).weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(stringResource(title), style = MaterialTheme.typography.titleMedium)
        Text(stringResource(text), style = MaterialTheme.typography.bodyMedium, color = SeddlyTheme.colors.muted)
    }
}
