package com.pearsonmedia.seddly.ui.share

import android.content.res.Resources
import com.pearsonmedia.seddly.R
import com.pearsonmedia.seddly.data.local.entity.CommitmentEntity
import com.pearsonmedia.seddly.data.local.entity.CommitmentStatus
import com.pearsonmedia.seddly.domain.DeadlineRules
import com.pearsonmedia.seddly.ui.components.formatDay
import com.pearsonmedia.seddly.ui.components.formatLongDay
import com.pearsonmedia.seddly.ui.components.formatMoney
import com.pearsonmedia.seddly.ui.label

/** The dispute summary made on the phone, for when the AI cannot be reached. Lists facts and adds nothing. */
object TimelineText {
    fun build(resources: Resources, name: String, commitments: List<CommitmentEntity>): String {
        val items = commitments.sortedBy { it.screenshotDate ?: it.createdAt }.map { c ->
            val details = listOfNotNull(
                c.deadline?.let { resources.getString(R.string.share_deadline, formatDay(it)) },
                c.dollarAmount?.let { resources.getString(R.string.share_amount, formatMoney(it)) },
                resources.getString(R.string.share_status, resources.getString(CommitmentStatus.fromValue(c.status).label))
            )
            "${formatLongDay(DeadlineRules.toLocalDate(c.screenshotDate ?: c.createdAt))}\n${c.summary}\n${details.joinToString(". ")}."
        }
        fun count(status: CommitmentStatus) = commitments.count { it.status == status.value }
        return listOf(
            resources.getString(R.string.timeline_heading, name),
            items.joinToString("\n\n"),
            resources.getQuantityString(
                R.plurals.timeline_totals, commitments.size, commitments.size,
                count(CommitmentStatus.FULFILLED), count(CommitmentStatus.OVERDUE), count(CommitmentStatus.DISPUTED)
            )
        ).joinToString("\n\n")
    }
}
