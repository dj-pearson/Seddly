package com.pearsonmedia.seddly.ui.share

import android.content.res.Resources
import androidx.annotation.StringRes
import com.pearsonmedia.seddly.R
import com.pearsonmedia.seddly.data.local.entity.CommitmentCategory
import com.pearsonmedia.seddly.data.local.entity.CommitmentEntity
import com.pearsonmedia.seddly.data.local.entity.CommitmentStatus
import com.pearsonmedia.seddly.domain.DeadlineRules
import com.pearsonmedia.seddly.domain.PersonSummary
import com.pearsonmedia.seddly.ui.components.formatLongDay
import com.pearsonmedia.seddly.ui.components.formatMoney
import java.time.LocalDate

/**
 * A letter asking for open commitments to be kept. It states what was recorded
 * and asks for an answer. It names no law or remedy, because which ones apply
 * depends on the place and the facts.
 */
object LetterText {
    /** What a letter can be about. Personal promises use the general wording. */
    val CATEGORIES = listOf(
        CommitmentCategory.UNCATEGORIZED, CommitmentCategory.HOUSING, CommitmentCategory.FREELANCE,
        CommitmentCategory.PURCHASES, CommitmentCategory.MEDICAL, CommitmentCategory.INSURANCE
    )

    /** Oldest first. */
    fun outstanding(person: PersonSummary): List<CommitmentEntity> = person.commitments
        .filter { DeadlineRules.isOpen(it.status) || it.status == CommitmentStatus.DISPUTED.value }
        .sortedBy { it.createdAt }

    /** The kind most of the open commitments are of. */
    fun suggestedCategory(person: PersonSummary): CommitmentCategory = outstanding(person)
        .map { CommitmentCategory.fromValue(it.category) }.filter { it in CATEGORIES }
        .groupingBy { it }.eachCount().maxByOrNull { it.value }?.key ?: CommitmentCategory.UNCATEGORIZED

    fun build(resources: Resources, person: PersonSummary, category: CommitmentCategory, sender: String, now: Long = System.currentTimeMillis()): String {
        val today: LocalDate = DeadlineRules.toLocalDate(now)
        val items = outstanding(person).mapIndexed { index, c -> item(resources, index + 1, c, now) }
        return listOf(
            formatLongDay(today),
            resources.getString(R.string.letter_header, person.name, sender, resources.getString(subject(category))),
            resources.getString(opening(category)),
            resources.getString(R.string.letter_list),
            items.joinToString("\n\n"),
            resources.getString(R.string.letter_closing),
            resources.getString(R.string.letter_signature, sender)
        ).joinToString("\n\n")
    }

    private fun item(resources: Resources, number: Int, c: CommitmentEntity, now: Long): String = listOfNotNull(
        resources.getString(R.string.letter_item, number, c.summary),
        resources.getString(R.string.letter_item_recorded, day(c.screenshotDate ?: c.createdAt)),
        c.deadline?.let { resources.getString(R.string.letter_item_deadline, day(it)) },
        c.deadline?.takeIf { DeadlineRules.isPast(it, now) }?.let {
            val days = (-DeadlineRules.daysUntil(it, now)).toInt()
            resources.getQuantityString(R.plurals.letter_item_late, days, days)
        },
        c.dollarAmount?.let { resources.getString(R.string.letter_item_amount, formatMoney(it)) }
    ).joinToString("\n")

    private fun day(time: Long) = formatLongDay(DeadlineRules.toLocalDate(time))

    @StringRes
    private fun subject(category: CommitmentCategory) = when (category) {
        CommitmentCategory.HOUSING -> R.string.letter_subject_housing
        CommitmentCategory.FREELANCE -> R.string.letter_subject_freelance
        CommitmentCategory.PURCHASES -> R.string.letter_subject_purchases
        CommitmentCategory.MEDICAL -> R.string.letter_subject_medical
        CommitmentCategory.INSURANCE -> R.string.letter_subject_insurance
        CommitmentCategory.PERSONAL, CommitmentCategory.UNCATEGORIZED -> R.string.letter_subject_general
    }

    @StringRes
    private fun opening(category: CommitmentCategory) = when (category) {
        CommitmentCategory.HOUSING -> R.string.letter_opening_housing
        CommitmentCategory.FREELANCE -> R.string.letter_opening_freelance
        CommitmentCategory.PURCHASES -> R.string.letter_opening_purchases
        CommitmentCategory.MEDICAL -> R.string.letter_opening_medical
        CommitmentCategory.INSURANCE -> R.string.letter_opening_insurance
        CommitmentCategory.PERSONAL, CommitmentCategory.UNCATEGORIZED -> R.string.letter_opening_general
    }
}
