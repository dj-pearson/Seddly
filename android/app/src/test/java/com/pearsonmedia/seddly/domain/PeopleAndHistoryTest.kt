package com.pearsonmedia.seddly.domain

import com.pearsonmedia.seddly.data.local.entity.EntityProfile
import com.pearsonmedia.seddly.support.commitment
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.time.LocalDate
import java.time.ZoneId

class PeopleAndHistoryTest {
    private val zone: ZoneId = ZoneId.of("America/New_York")
    private val today: LocalDate = LocalDate.of(2026, 6, 15)
    private fun at(daysAgo: Long, hour: Int = 12) = today.minusDays(daysAgo).atTime(hour, 0).atZone(zone).toInstant().toEpochMilli()
    private fun row(status: String, createdDaysAgo: Long = 1, name: String = "Acme") =
        commitment(status = status, entityName = name).copy(createdAt = at(createdDaysAgo))

    private fun person(vararg statuses: String) = PersonSummary("p", "Acme", statuses.map { row(it) })

    @Test
    fun `the score counts only kept and missed commitments`() {
        assertNull(person("pending", "disputed", "dismissed").fulfilmentRate)
        assertEquals(100, person("fulfilled", "pending", "disputed").fulfilmentRate)
        assertEquals(67, person("fulfilled", "fulfilled", "overdue", "dismissed").fulfilmentRate)
        assertEquals(0, person("overdue").fulfilmentRate)
    }

    @Test
    fun `time to fulfil is measured in the user's days`() {
        val quick = row("fulfilled").copy(createdAt = at(3, hour = 23), fulfilledAt = at(2, hour = 1))
        val slow = row("fulfilled").copy(createdAt = at(10), fulfilledAt = at(5))
        assertEquals(3, PersonSummary("p", "Acme", listOf(quick, slow, row("pending"))).averageDaysToFulfil(zone))
        assertNull(person("pending").averageDaysToFulfil(zone))
    }

    @Test
    fun `people are matched like names are saved, and need a commitment`() {
        val profiles = listOf(EntityProfile(id = "1", name = "José"), EntityProfile(id = "2", name = "Empty"))
        val people = PersonSummary.of(profiles, listOf(row("pending", 5, "jose"), row("pending", 1, "José ")))
        assertEquals(listOf("1"), people.map { it.id })
        assertEquals(listOf(at(1), at(5)), people.single().commitments.map { it.createdAt })
    }

    @Test
    fun `a plan hides only old finished commitments`() {
        val rows = listOf(row("fulfilled", 30), row("fulfilled", 31), row("dismissed", 400), row("overdue", 400), row("disputed", 400))
        fun shown(tier: SubscriptionTier) = History.of(rows, tier, at(0, hour = 20), zone).let { it.shown.size to it.hiddenCount }
        assertEquals(3 to 2, shown(SubscriptionTier.FREE))
        assertEquals(4 to 1, shown(SubscriptionTier.PRO))
        assertEquals(5 to 0, shown(SubscriptionTier.PRO_PLUS))
    }
}
