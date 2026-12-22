package com.pearsonmedia.seddly.domain

import java.time.LocalDate
import java.time.ZoneId

/** Snoozed commitments come back at the start of a day, not at the minute the button was pressed. */
object Snooze {
    val CHOICES = listOf(1, 3, 7)

    fun until(day: LocalDate, zone: ZoneId = ZoneId.systemDefault()): Long = day.atStartOfDay(zone).toInstant().toEpochMilli()

    fun days(count: Int, zone: ZoneId = ZoneId.systemDefault()): Long = until(LocalDate.now(zone).plusDays(count.toLong()), zone)
}
