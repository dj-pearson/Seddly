package com.pearsonmedia.seddly.domain

import com.pearsonmedia.seddly.data.local.entity.CommitmentStatus
import com.pearsonmedia.seddly.data.local.entity.UrgencyLevel
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId
import java.time.ZoneOffset
import java.time.temporal.ChronoUnit

/**
 * The one definition of "deadline", "overdue" and "approaching", matching
 * DeadlineRules.swift on iOS.
 *
 * Deadlines are day-granular: a commitment is overdue only once that whole day
 * has ended in the user's time zone.
 */
object DeadlineRules {
    const val APPROACHING_WINDOW_DAYS = 6L
    private val REMINDER_TIME: LocalTime = LocalTime.of(9, 0)

    /** Stored at local noon so a small time-zone change does not move the day. */
    fun toMillis(day: LocalDate, zone: ZoneId = ZoneId.systemDefault()): Long =
        day.atTime(LocalTime.NOON).atZone(zone).toInstant().toEpochMilli()

    fun toLocalDate(deadline: Long, zone: ZoneId = ZoneId.systemDefault()): LocalDate =
        Instant.ofEpochMilli(deadline).atZone(zone).toLocalDate()

    /** Material date pickers speak UTC midnight, whatever the device zone is. */
    fun fromPicker(utcMidnight: Long, zone: ZoneId = ZoneId.systemDefault()): Long =
        toMillis(Instant.ofEpochMilli(utcMidnight).atZone(ZoneOffset.UTC).toLocalDate(), zone)

    fun toPicker(deadline: Long, zone: ZoneId = ZoneId.systemDefault()): Long =
        toLocalDate(deadline, zone).atStartOfDay(ZoneOffset.UTC).toInstant().toEpochMilli()

    /** First instant at which the deadline counts as missed. */
    fun overdueInstant(deadline: Long, zone: ZoneId = ZoneId.systemDefault()): Long =
        toLocalDate(deadline, zone).plusDays(1).atStartOfDay(zone).toInstant().toEpochMilli()

    fun isPast(
        deadline: Long,
        now: Long = System.currentTimeMillis(),
        zone: ZoneId = ZoneId.systemDefault()
    ): Boolean = now >= overdueInstant(deadline, zone)

    /** Deadlines earlier than this are past, so SQL can compare without knowing the zone. */
    fun overdueCutoff(now: Long = System.currentTimeMillis(), zone: ZoneId = ZoneId.systemDefault()): Long =
        toLocalDate(now, zone).atStartOfDay(zone).toInstant().toEpochMilli()

    /** Whole calendar days from today to the deadline. Negative once missed. */
    fun daysUntil(
        deadline: Long,
        now: Long = System.currentTimeMillis(),
        zone: ZoneId = ZoneId.systemDefault()
    ): Long = ChronoUnit.DAYS.between(toLocalDate(now, zone), toLocalDate(deadline, zone))

    fun isOverdue(
        status: String,
        deadline: Long?,
        now: Long = System.currentTimeMillis(),
        zone: ZoneId = ZoneId.systemDefault()
    ): Boolean = when (status) {
        CommitmentStatus.OVERDUE.value -> true
        CommitmentStatus.PENDING.value -> deadline != null && isPast(deadline, now, zone)
        else -> false
    }

    fun urgency(
        status: String,
        deadline: Long?,
        now: Long = System.currentTimeMillis(),
        zone: ZoneId = ZoneId.systemDefault()
    ): UrgencyLevel = when {
        !isOpen(status) -> UrgencyLevel.NONE
        isOverdue(status, deadline, now, zone) -> UrgencyLevel.OVERDUE
        deadline == null -> UrgencyLevel.NONE
        daysUntil(deadline, now, zone) <= APPROACHING_WINDOW_DAYS -> UrgencyLevel.APPROACHING
        else -> UrgencyLevel.SAFE
    }

    /**
     * Status after time passes or the deadline is edited. Only moves between
     * pending and overdue; a decision the user made is never touched.
     */
    fun reconciledStatus(
        status: String,
        deadline: Long?,
        now: Long = System.currentTimeMillis(),
        zone: ZoneId = ZoneId.systemDefault()
    ): String = when {
        !isOpen(status) -> status
        deadline != null && isPast(deadline, now, zone) -> CommitmentStatus.OVERDUE.value
        else -> CommitmentStatus.PENDING.value
    }

    fun isOpen(status: String): Boolean =
        status == CommitmentStatus.PENDING.value || status == CommitmentStatus.OVERDUE.value

    /** Instants already gone are null. */
    data class ReminderPlan(val approaching: Long? = null, val overdue: Long? = null)

    /** 09:00 the day before the deadline, and 09:00 on the first overdue day. */
    fun reminderPlan(
        status: String,
        deadline: Long?,
        now: Long = System.currentTimeMillis(),
        zone: ZoneId = ZoneId.systemDefault()
    ): ReminderPlan {
        if (deadline == null || !isOpen(status)) return ReminderPlan()
        val day = toLocalDate(deadline, zone)
        fun nineAm(offset: Long): Long? =
            day.plusDays(offset).atTime(REMINDER_TIME).atZone(zone).toInstant().toEpochMilli().takeIf { it > now }
        return ReminderPlan(approaching = nineAm(-1), overdue = nineAm(1))
    }
}
