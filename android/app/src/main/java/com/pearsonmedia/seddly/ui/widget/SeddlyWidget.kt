package com.pearsonmedia.seddly.ui.widget

import android.content.Context
import android.content.Intent
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.net.toUri
import androidx.glance.GlanceId
import androidx.glance.GlanceModifier
import androidx.glance.GlanceTheme
import androidx.glance.LocalContext
import androidx.glance.LocalSize
import androidx.glance.action.clickable
import androidx.glance.appwidget.GlanceAppWidget
import androidx.glance.appwidget.GlanceAppWidgetReceiver
import androidx.glance.appwidget.SizeMode
import androidx.glance.appwidget.action.actionStartActivity
import androidx.glance.appwidget.cornerRadius
import androidx.glance.appwidget.provideContent
import androidx.glance.background
import androidx.glance.layout.Alignment
import androidx.glance.layout.Box
import androidx.glance.layout.Column
import androidx.glance.layout.Row
import androidx.glance.layout.Spacer
import androidx.glance.layout.fillMaxSize
import androidx.glance.layout.fillMaxWidth
import androidx.glance.layout.height
import androidx.glance.layout.padding
import androidx.glance.layout.width
import androidx.glance.material3.ColorProviders
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextStyle
import com.pearsonmedia.seddly.R
import com.pearsonmedia.seddly.data.local.dao.CommitmentDao
import com.pearsonmedia.seddly.data.local.dao.WidgetRow
import com.pearsonmedia.seddly.data.settings.AppSettings
import com.pearsonmedia.seddly.domain.DeadlineRules
import com.pearsonmedia.seddly.ui.MainActivity
import com.pearsonmedia.seddly.ui.components.dueLabel
import com.pearsonmedia.seddly.ui.theme.seddlyColorScheme
import dagger.hilt.EntryPoint
import dagger.hilt.InstallIn
import dagger.hilt.android.EntryPointAccessors
import dagger.hilt.components.SingletonComponent
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.first

/** What the widget shows, worked out apart from how it is drawn. */
data class WidgetState(val overdueCount: Int, val openCount: Int, val upcoming: List<WidgetRow>) {
    companion object {
        /** [all] come ordered by deadline, so the longest overdue is first. Snoozed ones are left out, as in the ledger. */
        fun from(all: List<WidgetRow>, now: Long = System.currentTimeMillis()): WidgetState {
            val rows = all.filter { it.snoozedUntil == null || it.snoozedUntil <= now }
            return WidgetState(
                // Counted from the deadline, not the stored status, which may be a day behind.
                overdueCount = rows.count { DeadlineRules.isOverdue(it.status, it.deadline, now) },
                openCount = rows.size,
                upcoming = rows
            )
        }
    }
}

/** The app's own colours in place of ones taken from the wallpaper. */
private val WidgetColors = ColorProviders(light = seddlyColorScheme(dark = false), dark = seddlyColorScheme(dark = true))

/** Overdue count and the next commitments due, read from the database on this device. */
class SeddlyWidget : GlanceAppWidget() {

    @EntryPoint
    @InstallIn(SingletonComponent::class)
    interface Dependencies {
        fun commitmentDao(): CommitmentDao
        fun settings(): AppSettings
    }

    override val sizeMode = SizeMode.Responsive(setOf(SMALL, MEDIUM, LARGE))

    override suspend fun provideGlance(context: Context, id: GlanceId) {
        val app = EntryPointAccessors.fromApplication(context.applicationContext, Dependencies::class.java)
        // With the app lock on, the home screen must not show what the app hides.
        val states = combine(app.commitmentDao().observeOpenForWidget(), app.settings().snapshot) { rows, settings ->
            if (settings.appLockEnabled) null else rows
        }
        val initial = states.first()
        provideContent {
            // Keeps following the database while the widget session is alive.
            val current by states.collectAsState(initial)
            GlanceTheme(WidgetColors) { WidgetContent(current?.let { WidgetState.from(it) }) }
        }
    }

    companion object {
        private val SMALL = DpSize(110.dp, 40.dp)
        private val MEDIUM = DpSize(180.dp, 110.dp)
        private val LARGE = DpSize(180.dp, 200.dp)
    }
}

@Composable
internal fun WidgetContent(state: WidgetState?) {
    val context = LocalContext.current
    val size = LocalSize.current
    val rowCount = when {
        size.height >= 200.dp -> 4
        size.height >= 110.dp -> 2
        else -> 0
    }
    Column(
        modifier = GlanceModifier
            .fillMaxSize()
            .background(GlanceTheme.colors.widgetBackground)
            .cornerRadius(16.dp)
            .padding(12.dp)
            .clickable(actionStartActivity(openIntent(context, "seddly://ledger")))
    ) {
        Header(state)
        if (state != null && rowCount > 0) {
            Spacer(GlanceModifier.height(6.dp))
            if (state.upcoming.isEmpty()) {
                Box(GlanceModifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    Text(
                        text = context.getString(R.string.widget_empty),
                        style = TextStyle(fontSize = 13.sp, color = GlanceTheme.colors.onSurfaceVariant)
                    )
                }
            } else {
                state.upcoming.take(rowCount).forEach { CommitmentRow(it) }
            }
        }
    }
}

@Composable
private fun Header(state: WidgetState?) {
    val context = LocalContext.current
    Row(GlanceModifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Text(
            text = context.getString(R.string.app_name),
            style = TextStyle(fontWeight = FontWeight.Bold, fontSize = 14.sp, color = GlanceTheme.colors.onSurface)
        )
        Spacer(GlanceModifier.width(8.dp))
        Text(
            text = when {
                state == null -> context.getString(R.string.widget_locked)
                state.overdueCount > 0 -> context.resources.getQuantityString(R.plurals.count_overdue, state.overdueCount, state.overdueCount)
                state.openCount > 0 -> context.resources.getQuantityString(R.plurals.count_open, state.openCount, state.openCount)
                else -> context.getString(R.string.widget_none)
            },
            maxLines = 1,
            style = TextStyle(
                fontSize = 13.sp,
                fontWeight = FontWeight.Medium,
                color = if (state != null && state.overdueCount > 0) GlanceTheme.colors.error else GlanceTheme.colors.onSurfaceVariant
            )
        )
    }
}

@Composable
private fun CommitmentRow(row: WidgetRow) {
    val context = LocalContext.current
    Column(
        GlanceModifier
            .fillMaxWidth()
            .padding(vertical = 4.dp)
            .clickable(actionStartActivity(openIntent(context, "seddly://commitment/${row.id}")))
    ) {
        Text(
            text = row.summary,
            maxLines = 1,
            style = TextStyle(fontSize = 13.sp, fontWeight = FontWeight.Medium, color = GlanceTheme.colors.onSurface)
        )
        val due = row.deadline?.let { dueLabel(context.resources, it) }
        Text(
            text = listOfNotNull(row.entityName, due).joinToString(" · "),
            maxLines = 1,
            style = TextStyle(
                fontSize = 12.sp,
                color = if (DeadlineRules.isOverdue(row.status, row.deadline)) GlanceTheme.colors.error
                else GlanceTheme.colors.onSurfaceVariant
            )
        )
    }
}

private fun openIntent(context: Context, link: String): Intent =
    Intent(context, MainActivity::class.java).setAction(Intent.ACTION_VIEW).setData(link.toUri())

class SeddlyWidgetReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget: GlanceAppWidget = SeddlyWidget()
}
