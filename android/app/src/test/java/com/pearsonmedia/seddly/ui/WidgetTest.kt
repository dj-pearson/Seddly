package com.pearsonmedia.seddly.ui

import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import androidx.glance.appwidget.testing.unit.runGlanceAppWidgetUnitTest
import androidx.glance.testing.unit.hasText
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.pearsonmedia.seddly.support.TestStorage
import com.pearsonmedia.seddly.support.commitment
import com.pearsonmedia.seddly.support.context
import com.pearsonmedia.seddly.support.day
import com.pearsonmedia.seddly.support.runTimed
import com.pearsonmedia.seddly.ui.widget.WidgetContent
import com.pearsonmedia.seddly.ui.widget.WidgetState
import kotlinx.coroutines.flow.first
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class WidgetTest {
    @get:Rule
    val storage = TestStorage()

    private fun render(state: WidgetState?, check: androidx.glance.appwidget.testing.unit.GlanceAppWidgetUnitTest.() -> Unit) =
        runGlanceAppWidgetUnitTest {
            setContext(context)
            setAppWidgetSize(DpSize(180.dp, 200.dp))
            provideComposable { WidgetContent(state) }
            check()
        }

    @Test
    fun `reads open commitments, overdue first`() = runTimed {
        storage.repository.create(commitment(id = "none"))
        storage.repository.create(commitment(id = "soon", summary = "Send keys", deadline = day(1)))
        storage.repository.create(commitment(id = "missed", summary = "Fix heater", deadline = day(-2)))
        storage.repository.create(commitment(id = "done", status = "fulfilled"))
        storage.repository.create(commitment(id = "maybe").copy(needsReview = true))
        val state = WidgetState.from(storage.database.commitmentDao().observeOpenForWidget().first())
        assertEquals(listOf("missed", "soon", "none"), state.upcoming.map { it.id })
        assertEquals(1, state.overdueCount)

        render(state) {
            onNode(hasText("Fix heater")).assertExists()
            onNode(hasText("2 days overdue")).assertExists()
            onNode(hasText("Due tomorrow")).assertExists()
        }
    }

    @Test
    fun `says so when there is nothing to show`() = render(WidgetState.from(emptyList())) {
        onNode(hasText(context.getString(com.pearsonmedia.seddly.R.string.widget_empty))).assertExists()
    }

    @Test
    fun `shows nothing while the app lock is on`() = render(null) {
        onNode(hasText(context.getString(com.pearsonmedia.seddly.R.string.widget_locked))).assertExists()
    }

    @Test
    fun `leaves out what is snoozed, as the ledger does`() = runTimed {
        storage.repository.create(commitment(id = "a", deadline = day(-1)))
        storage.repository.create(commitment(id = "b", deadline = day(-1)))
        val until = System.currentTimeMillis() + 60_000
        storage.repository.snooze("a", until)
        val rows = storage.database.commitmentDao().observeOpenForWidget().first()
        assertEquals(listOf("b"), WidgetState.from(rows).upcoming.map { it.id })
        assertEquals(1, WidgetState.from(rows).overdueCount)
        assertEquals(2, WidgetState.from(rows, now = until + 1).openCount)
    }
}
