package com.pearsonmedia.seddly.domain

import com.pearsonmedia.seddly.data.local.entity.UrgencyLevel
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.ZoneId
import java.time.ZoneOffset

class DeadlineRulesTest {
    private val zones = listOf("Pacific/Honolulu", "America/New_York", "UTC", "Asia/Kolkata", "Pacific/Kiritimati").map(ZoneId::of)
    private val day = LocalDate.of(2026, 3, 8) // US clocks change on this day.

    private fun at(zone: ZoneId, hour: Int, date: LocalDate = day, minute: Int = 0) =
        LocalDateTime.of(date.year, date.month, date.dayOfMonth, hour, minute).atZone(zone).toInstant().toEpochMilli()

    @Test
    fun `the picked day is the stored day in every zone`() {
        val picked = day.atStartOfDay(ZoneOffset.UTC).toInstant().toEpochMilli()
        zones.forEach { zone ->
            val stored = DeadlineRules.fromPicker(picked, zone)
            assertEquals(zone.id, day, DeadlineRules.toLocalDate(stored, zone))
            assertEquals(zone.id, picked, DeadlineRules.toPicker(stored, zone))
        }
    }

    @Test
    fun `overdue starts when the local day has ended`() = zones.forEach { zone ->
        val deadline = DeadlineRules.toMillis(day, zone)
        assertFalse(zone.id, DeadlineRules.isOverdue("pending", deadline, at(zone, 23, minute = 59), zone))
        assertTrue(zone.id, DeadlineRules.isOverdue("pending", deadline, at(zone, 0, day.plusDays(1)), zone))
        assertFalse(zone.id, DeadlineRules.isOverdue("fulfilled", deadline, at(zone, 0, day.plusDays(9)), zone))
        // The SQL shortcut agrees with the rule.
        assertFalse(zone.id, deadline < DeadlineRules.overdueCutoff(at(zone, 23, minute = 59), zone))
        assertTrue(zone.id, deadline < DeadlineRules.overdueCutoff(at(zone, 0, day.plusDays(1)), zone))
    }

    @Test
    fun `days are counted on the calendar, not in 24-hour blocks`() = zones.forEach { zone ->
        val deadline = DeadlineRules.toMillis(day.plusDays(1), zone)
        assertEquals(1, DeadlineRules.daysUntil(deadline, at(zone, 23), zone))
        assertEquals(0, DeadlineRules.daysUntil(deadline, at(zone, 1, day.plusDays(1)), zone))
        assertEquals(-1, DeadlineRules.daysUntil(deadline, at(zone, 1, day.plusDays(2)), zone))
    }

    @Test
    fun `urgency bands`() {
        val zone = ZoneId.of("America/New_York")
        val now = at(zone, 10)
        fun urgency(offset: Long, status: String = "pending") =
            DeadlineRules.urgency(status, DeadlineRules.toMillis(day.plusDays(offset), zone), now, zone)
        assertEquals(UrgencyLevel.OVERDUE, urgency(-1))
        assertEquals(UrgencyLevel.APPROACHING, urgency(0))
        assertEquals(UrgencyLevel.APPROACHING, urgency(6))
        assertEquals(UrgencyLevel.SAFE, urgency(7))
        assertEquals(UrgencyLevel.NONE, urgency(-1, "dismissed"))
        assertEquals(UrgencyLevel.NONE, DeadlineRules.urgency("pending", null, now, zone))
    }

    @Test
    fun `moving a deadline moves the status, except one the user chose`() {
        val zone = ZoneId.of("UTC")
        val now = at(zone, 10)
        val past = DeadlineRules.toMillis(day.minusDays(1), zone)
        val future = DeadlineRules.toMillis(day.plusDays(1), zone)
        assertEquals("overdue", DeadlineRules.reconciledStatus("pending", past, now, zone))
        assertEquals("pending", DeadlineRules.reconciledStatus("overdue", future, now, zone))
        assertEquals("pending", DeadlineRules.reconciledStatus("overdue", null, now, zone))
        assertEquals("disputed", DeadlineRules.reconciledStatus("disputed", past, now, zone))
    }

    @Test
    fun `reminders come at nine the day before and the day after`() = zones.forEach { zone ->
        val deadline = DeadlineRules.toMillis(day, zone)
        val plan = DeadlineRules.reminderPlan("pending", deadline, at(zone, 8, day.minusDays(1)), zone)
        assertEquals(zone.id, at(zone, 9, day.minusDays(1)), plan.approaching)
        assertEquals(zone.id, at(zone, 9, day.plusDays(1)), plan.overdue)
        val late = DeadlineRules.reminderPlan("pending", deadline, at(zone, 9, day.minusDays(1)), zone)
        assertNull(late.approaching)
        assertEquals(DeadlineRules.ReminderPlan(), DeadlineRules.reminderPlan("fulfilled", deadline, 0, zone))
        assertEquals(DeadlineRules.ReminderPlan(), DeadlineRules.reminderPlan("pending", null, 0, zone))
    }
}
