package com.pearsonmedia.seddly.ui

import android.content.Intent
import androidx.compose.ui.test.SemanticsNodeInteraction
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isSelected
import androidx.compose.ui.test.junit4.createEmptyComposeRule
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextInput
import androidx.core.net.toUri
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.pearsonmedia.seddly.SeddlyApplication
import com.pearsonmedia.seddly.support.context
import com.pearsonmedia.seddly.ui.widget.SeddlyWidget
import dagger.hilt.android.EntryPointAccessors
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertTrue
import org.junit.After
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.android.controller.ActivityController
import org.robolectric.annotation.Config

/** What other apps can make the real app do, and what survives a recreated activity. */
@RunWith(AndroidJUnit4::class)
@Config(application = SeddlyApplication::class, qualifiers = "w411dp-h891dp-xhdpi")
class LaunchTest {
    @get:Rule
    val compose = createEmptyComposeRule()

    /** The settings are one object for the whole process, so one test would decide where the next one starts. */
    @Before
    @After
    fun startOver() = runBlocking<Unit> {
        EntryPointAccessors.fromApplication(context, SeddlyWidget.Dependencies::class.java).settings().clear(keepIntroductionDone = false)
    }

    private fun text(text: String): SemanticsNodeInteraction = find(hasText(text))

    private fun find(matcher: androidx.compose.ui.test.SemanticsMatcher): SemanticsNodeInteraction {
        compose.waitUntil(10_000) { compose.onAllNodes(matcher).fetchSemanticsNodes().isNotEmpty() }
        return compose.onAllNodes(matcher)[0]
    }

    /** ActivityScenario finds its activity by the intent, which the app takes away. */
    private fun launch(link: String? = null): ActivityController<MainActivity> = Robolectric.buildActivity(
        MainActivity::class.java,
        Intent(context, MainActivity::class.java).apply {
            if (link != null) setAction(Intent.ACTION_VIEW).setData(link.toUri())
        }
    ).setup()

    /** The navigation library follows these extras to any screen, with any arguments, whoever sent them. */
    @Test
    fun `an internal screen cannot be opened from outside`() {
        val intent = Intent(context, MainActivity::class.java)
            .putExtra("android-support-nav:controller:deepLinkIds", intArrayOf(0, "android-app://androidx.navigation/audit".hashCode()))
        Robolectric.buildActivity(MainActivity::class.java, intent).setup().use {
            text("Skip").performClick()
            text("No commitments yet").assertIsDisplayed()
        }
    }

    @Test
    fun `a link waits behind the introduction, even when the phone is turned`() {
        launch("seddly://subscription").use { scenario ->
            text("Skip")
            scenario.recreate()
            text("Skip").performClick()
            text("Restore purchases").assertExists()
            // Done once, not again after the next turn.
            find(hasContentDescription("Close") and hasClickAction()).performClick()
            text("No commitments yet").assertIsDisplayed()
            scenario.recreate()
            text("No commitments yet").assertIsDisplayed()
        }
    }

    @Test
    fun `tapping Back twice goes back once`() {
        launch().use {
            text("Skip").performClick()
            find(hasContentDescription("Add commitment")).performClick()
            text("Add manually").performClick()
            text("Who made the promise")
            val back = find(hasContentDescription("Back"))
            compose.mainClock.autoAdvance = false
            back.performClick()
            back.performClick()
            compose.mainClock.autoAdvance = true
            compose.waitForIdle()
            assertTrue(compose.onAllNodes(hasText("No commitments yet")).fetchSemanticsNodes().isNotEmpty())
        }
    }

    @Test
    @Config(qualifiers = "w1000dp-h800dp-xhdpi")
    fun `a tablet shows the list and the chosen commitment side by side`() {
        launch().use { scenario ->
            text("Skip").performClick()
            text("Choose a commitment to see it here").assertIsDisplayed()
            find(hasContentDescription("Add commitment")).performClick()
            text("Add manually").performClick()
            text("Who made the promise").performTextInput("Priya")
            text("What was promised").performTextInput("Send the lease")
            text("Save").performScrollTo().performClick()
            compose.waitUntil(10_000) { compose.onAllNodes(hasText("Save")).fetchSemanticsNodes().isEmpty() }

            find(hasText("Send the lease") and hasClickAction()).performClick()
            text("Mark fulfilled").assertIsDisplayed()
            find(isSelected() and hasText("Send the lease")).assertIsDisplayed()
            scenario.recreate()
            text("Mark fulfilled").assertIsDisplayed()

            find(hasContentDescription("Back")).performClick()
            text("Choose a commitment to see it here").assertIsDisplayed()
            find(hasText("Send the lease") and hasClickAction()).assertIsDisplayed()
        }
    }
}
