package com.pearsonmedia.seddly.ui.components

import android.content.res.Resources
import android.text.format.DateFormat
import androidx.compose.runtime.Composable
import androidx.compose.ui.platform.LocalResources
import com.pearsonmedia.seddly.R
import com.pearsonmedia.seddly.data.local.entity.CommitmentEntity
import com.pearsonmedia.seddly.data.local.entity.CommitmentStatus
import com.pearsonmedia.seddly.domain.DeadlineRules
import java.text.NumberFormat
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.Currency
import java.util.Locale

fun formatDay(time: Long): String =
    DeadlineRules.toLocalDate(time).format(DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM))

/** For letters and documents. */
fun formatLongDay(day: LocalDate): String = day.format(DateTimeFormatter.ofLocalizedDate(FormatStyle.LONG))

fun formatDayAndTime(time: Long): String = Instant.ofEpochMilli(time).atZone(ZoneId.systemDefault())
    .format(DateTimeFormatter.ofLocalizedDateTime(FormatStyle.MEDIUM, FormatStyle.SHORT))

/** "Mar 12", with the year only when it is not this one. */
fun formatShortDay(time: Long, now: Long = System.currentTimeMillis()): String {
    val day = DeadlineRules.toLocalDate(time)
    if (day.year != DeadlineRules.toLocalDate(now).year) return formatDay(time)
    val locale = Locale.getDefault()
    return day.format(DateTimeFormatter.ofPattern(DateFormat.getBestDateTimePattern(locale, "MMMd"), locale))
}

/** The ledger stores US dollars, shown in the user's own number format. */
fun formatMoney(amount: Double): String = NumberFormat.getCurrencyInstance().apply {
    currency = Currency.getInstance("USD")
    if (amount % 1.0 == 0.0) maximumFractionDigits = 0
}.format(amount)

/** "Due today", "Due in 3 days", "2 days overdue", or the date when it is far off. */
fun dueLabel(resources: Resources, deadline: Long, now: Long = System.currentTimeMillis()): String {
    val days = DeadlineRules.daysUntil(deadline, now)
    return when {
        days < 0 -> resources.getQuantityString(R.plurals.days_overdue, (-days).toInt(), (-days).toInt())
        days == 0L -> resources.getString(R.string.due_today)
        days == 1L -> resources.getString(R.string.due_tomorrow)
        days <= DeadlineRules.APPROACHING_WINDOW_DAYS -> resources.getQuantityString(R.plurals.due_in_days, days.toInt(), days.toInt())
        else -> resources.getString(R.string.due_on, formatShortDay(deadline, now))
    }
}

/** The one line that says when: "Due Dec 20, 2 days late", "Fulfilled Mar 12", "No deadline". */
fun whenLabel(resources: Resources, commitment: CommitmentEntity, now: Long = System.currentTimeMillis()): String {
    val deadline = commitment.deadline
    return when {
        commitment.isSnoozed(now) -> resources.getString(R.string.snoozed_until, formatShortDay(commitment.snoozedUntil!!, now))
        commitment.status == CommitmentStatus.FULFILLED.value ->
            resources.getString(R.string.fulfilled_on, formatShortDay(commitment.fulfilledAt ?: commitment.updatedAt, now))
        deadline == null -> resources.getString(R.string.no_deadline)
        DeadlineRules.isOverdue(commitment.status, deadline, now) -> {
            val days = (-DeadlineRules.daysUntil(deadline, now)).toInt()
            resources.getQuantityString(R.plurals.due_days_late, days, formatShortDay(deadline, now), days)
        }
        DeadlineRules.isOpen(commitment.status) -> dueLabel(resources, deadline, now)
        else -> resources.getString(R.string.due_on, formatShortDay(deadline, now))
    }
}

@Composable
fun dueLabel(deadline: Long): String = dueLabel(LocalResources.current, deadline)

@Composable
fun whenLabel(commitment: CommitmentEntity): String = whenLabel(LocalResources.current, commitment)
