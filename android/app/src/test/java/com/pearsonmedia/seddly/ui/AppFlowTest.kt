package com.pearsonmedia.seddly.ui

import android.view.WindowManager
import androidx.compose.ui.test.SemanticsNodeInteraction
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isDialog
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithContentDescription
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextInput
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.pearsonmedia.seddly.SeddlyApplication
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config

/** Starts the real app, with its real dependencies, and goes where a new user goes. */
@RunWith(AndroidJUnit4::class)
@Config(application = SeddlyApplication::class, qualifiers = "w411dp-h891dp-xhdpi")
class AppFlowTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private fun text(text: String): SemanticsNodeInteraction {
        compose.waitUntil(10_000) { compose.onAllNodesWithText(text).fetchSemanticsNodes().isNotEmpty() }
        return compose.onAllNodesWithText(text)[0]
    }

    private fun icon(name: String): SemanticsNodeInteraction {
        compose.waitUntil(10_000) { compose.onAllNodesWithContentDescription(name).fetchSemanticsNodes().isNotEmpty() }
        return compose.onNodeWithContentDescription(name)
    }

    /** The form shows the same words as the page behind it, so wait until it has closed. */
    private fun save() {
        text("Save").performScrollTo().performClick()
        compose.waitUntil(10_000) { compose.onAllNodesWithText("Save").fetchSemanticsNodes().isEmpty() }
    }

    @Test
    fun `from the introduction to a fulfilled commitment and its profile`() {
        text("Skip").performClick()
        text("No commitments yet").assertIsDisplayed()
        assertEquals(0, compose.activity.window.attributes.flags and WindowManager.LayoutParams.FLAG_SECURE)

        icon("Add commitment").performClick()
        text("Add manually").performClick()
        text("Who made the promise").performTextInput("Priya")
        text("What was promised").performTextInput("Send the lease")
        save()

        text("Send the lease").performClick()
        icon("Edit").performClick()
        text("Notes").performScrollTo().performTextInput("Called twice")
        save()
        text("Called twice").assertExists()
        text("Mark fulfilled").performClick()
        text("Fulfilled").assertExists()

        text("Priya").performClick()
        text("100%").assertIsDisplayed()
        icon("Back").performClick()
        icon("Back").performClick()

        text("People").performClick()
        text("1 commitment").assertIsDisplayed()
        text("Settings").performClick()
        // Until then the offer to undo lies over the rows.
        compose.waitUntil(30_000) { compose.onAllNodesWithText("Undo").fetchSemanticsNodes().isEmpty() }
        text("What was sent").performScrollTo().performClick()
        text("Seddly has not sent any commitments or screenshot text from this phone.").assertIsDisplayed()
        icon("Back").performClick()

        text("Delete all data").performScrollTo().performClick()
        compose.onNode(isDialog()).assertExists()
        text("Delete everything").performClick()
        // Everything is gone, the record that the introduction was seen included.
        compose.waitUntil(10_000) { compose.onAllNodes(hasText("Keep track of what people promise you")).fetchSemanticsNodes().isNotEmpty() }
    }
}
