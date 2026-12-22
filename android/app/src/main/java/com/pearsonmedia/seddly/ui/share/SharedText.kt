package com.pearsonmedia.seddly.ui.share

import android.content.Intent
import android.content.res.Resources
import android.provider.CalendarContract
import com.pearsonmedia.seddly.R
import com.pearsonmedia.seddly.data.local.entity.CommitmentEntity
import com.pearsonmedia.seddly.data.local.entity.CommitmentStatus
import com.pearsonmedia.seddly.domain.DeadlineRules
import com.pearsonmedia.seddly.ui.components.formatDay
import com.pearsonmedia.seddly.ui.components.formatMoney
import com.pearsonmedia.seddly.ui.label

/** What a commitment looks like in another app. */
object SharedText {
    /** The record itself, for the user's own use or as evidence. */
    fun record(resources: Resources, c: CommitmentEntity): String = listOfNotNull(
        resources.getString(R.string.share_who, c.entityName),
        resources.getString(R.string.share_what, c.summary),
        c.deadline?.let { resources.getString(R.string.share_deadline, formatDay(it)) },
        c.dollarAmount?.let { resources.getString(R.string.share_amount, formatMoney(it)) },
        resources.getString(R.string.share_status, resources.getString(CommitmentStatus.fromValue(c.status).label)),
        resources.getString(R.string.share_recorded, formatDay(c.screenshotDate ?: c.createdAt)),
        c.fullText.trim().takeIf { it.isNotEmpty() && it != c.summary }?.let { "\n" + resources.getString(R.string.share_original, it) }
    ).joinToString("\n")

    /** A polite message to the person who made the promise. */
    fun reminder(resources: Resources, c: CommitmentEntity): String = listOfNotNull(
        resources.getString(R.string.reminder_message_opening, c.entityName, c.summary),
        c.deadline?.let {
            resources.getString(if (DeadlineRules.isPast(it)) R.string.reminder_message_was_due else R.string.reminder_message_due, formatDay(it))
        },
        resources.getString(R.string.reminder_message_closing)
    ).joinToString("\n\n")

    fun send(text: String, title: String): Intent = Intent.createChooser(
        Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text), title
    )

    /**
     * Opens the calendar app with the event filled in. The person saves it there,
     * so Seddly needs no access to the calendar.
     */
    fun calendarEvent(resources: Resources, c: CommitmentEntity): Intent? {
        val deadline = c.deadline ?: return null
        val notes = listOfNotNull(c.dollarAmount?.let { resources.getString(R.string.share_amount, formatMoney(it)) }, c.notes)
        return Intent(Intent.ACTION_INSERT, CalendarContract.Events.CONTENT_URI)
            // Noon falls on the right day whether the calendar reads it as local time or UTC.
            .putExtra(CalendarContract.EXTRA_EVENT_BEGIN_TIME, deadline)
            .putExtra(CalendarContract.EXTRA_EVENT_END_TIME, deadline)
            .putExtra(CalendarContract.EXTRA_EVENT_ALL_DAY, true)
            .putExtra(CalendarContract.Events.TITLE, resources.getString(R.string.notification_commitment_text, c.entityName, c.summary))
            .putExtra(CalendarContract.Events.DESCRIPTION, notes.joinToString("\n"))
    }
}
