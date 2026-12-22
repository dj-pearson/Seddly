package com.pearsonmedia.seddly.ui

import android.content.Intent
import android.provider.CalendarContract
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.pearsonmedia.seddly.data.local.entity.CommitmentCategory
import com.pearsonmedia.seddly.domain.DeadlineRules
import com.pearsonmedia.seddly.domain.PersonSummary
import com.pearsonmedia.seddly.support.commitment
import com.pearsonmedia.seddly.support.context
import com.pearsonmedia.seddly.ui.share.LetterText
import com.pearsonmedia.seddly.ui.share.SharedText
import com.pearsonmedia.seddly.ui.share.TimelineText
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.time.LocalDate

@RunWith(AndroidJUnit4::class)
class SharedTextTest {
    private val resources = context.resources
    private fun on(month: Int, day: Int) = DeadlineRules.toMillis(LocalDate.of(2026, month, day))
    private val person = PersonSummary(
        "p", "Harbor Rentals",
        listOf(
            commitment(summary = "Repaint the hall", status = "disputed").copy(createdAt = on(2, 1), category = "housing"),
            commitment(summary = "Fix the heater", status = "overdue", deadline = on(3, 2)).copy(createdAt = on(1, 5), category = "housing", dollarAmount = 1800.0),
            commitment(summary = "Return the key", status = "fulfilled").copy(createdAt = on(1, 1), category = "personal")
        )
    )

    @Test
    fun `a letter lists what is open, oldest first, and claims no legal right`() {
        assertEquals(CommitmentCategory.HOUSING, LetterText.suggestedCategory(person))
        val letter = LetterText.build(resources, person, CommitmentCategory.HOUSING, "Sam Doe", now = on(3, 5))
        assertTrue(letter.startsWith("March 5, 2026\n\nTo: Harbor Rentals\nFrom: Sam Doe\nRe: Open repair"))
        assertTrue("1. Fix the heater\nRecorded: January 5, 2026\nDeadline: March 2, 2026\n3 days overdue\nAmount: $1,800\n\n2. Repaint the hall" in letter)
        assertFalse("Return the key" in letter)
        LetterText.CATEGORIES.forEach { category ->
            val text = LetterText.build(resources, person, category, "Sam").lowercase()
            listOf("breach", "warranty of habitability", "withhold", "court", "legal action", "rights", "commissioner").forEach { assertFalse("$category: $it", it in text) }
        }
    }

    @Test
    fun `the timeline states each fact once and counts them`() {
        val text = TimelineText.build(resources, person.name, person.commitments)
        assertTrue(text.indexOf("Return the key") < text.indexOf("Fix the heater"))
        assertTrue("January 5, 2026\nFix the heater\nDeadline: Mar 2, 2026. Amount: $1,800. Status: Overdue." in text)
        assertTrue(text.endsWith("3 commitments: 1 fulfilled, 1 overdue, 1 disputed."))
    }

    @Test
    fun `sharing and the calendar`() {
        val c = person.commitments[1]
        assertTrue("From: Acme\nPromise: Fix the heater\nDeadline: Mar 2, 2026\nAmount: $1,800\nStatus: Overdue" in SharedText.record(resources, c))
        assertTrue("It was due Mar 2, 2026." in SharedText.reminder(resources, c))
        assertNull(SharedText.calendarEvent(resources, person.commitments[0]))
        val event = checkNotNull(SharedText.calendarEvent(resources, c))
        assertEquals(Intent.ACTION_INSERT, event.action)
        assertEquals(on(3, 2), event.getLongExtra(CalendarContract.EXTRA_EVENT_BEGIN_TIME, 0))
        assertEquals("Acme: Fix the heater", event.getStringExtra(CalendarContract.Events.TITLE))
    }
}
