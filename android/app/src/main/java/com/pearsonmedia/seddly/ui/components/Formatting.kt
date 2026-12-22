package com.pearsonmedia.seddly.ui.components

import android.content.res.Resources
import androidx.compose.runtime.Composable
import androidx.compose.ui.platform.LocalResources
import com.pearsonmedia.seddly.R
import com.pearsonmedia.seddly.domain.DeadlineRules
import java.text.NumberFormat
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.Currency

fun formatDay(deadline: Long): String =
    DeadlineRules.toLocalDate(deadline).format(DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM))

/** The ledger stores US dollars, shown in the user's own number format. */
fun formatMoney(amount: Double): String =
    NumberFormat.getCurrencyInstance().apply { currency = Currency.getInstance("USD") }.format(amount)

/** "Due today", "Due in 3 days", "2 days overdue", or the date when it is far off. */
fun dueLabel(resources: Resources, deadline: Long, now: Long = System.currentTimeMillis()): String {
    val days = DeadlineRules.daysUntil(deadline, now)
    return when {
        days < 0 -> resources.getQuantityString(R.plurals.days_overdue, (-days).toInt(), (-days).toInt())
        days == 0L -> resources.getString(R.string.due_today)
        days == 1L -> resources.getString(R.string.due_tomorrow)
        days <= DeadlineRules.APPROACHING_WINDOW_DAYS -> resources.getQuantityString(R.plurals.due_in_days, days.toInt(), days.toInt())
        else -> resources.getString(R.string.due_on, formatDay(deadline))
    }
}

@Composable
fun dueLabel(deadline: Long): String = dueLabel(LocalResources.current, deadline)
