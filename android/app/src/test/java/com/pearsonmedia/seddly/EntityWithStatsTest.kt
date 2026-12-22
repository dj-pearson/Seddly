package com.pearsonmedia.seddly

import com.pearsonmedia.seddly.data.local.entity.EntityWithStats
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/**
 * Unit tests for EntityWithStats accountability scoring.
 * Mirrors iOS LocalEntity accountability score tests.
 */
class EntityWithStatsTest {

    private fun createEntity(
        total: Int = 10,
        fulfilled: Int = 0,
        overdue: Int = 0,
        pending: Int = 0,
        disputed: Int = 0,
        dismissed: Int = 0
    ) = EntityWithStats(
        id = "test-id",
        name = "Test Entity",
        totalCommitments = total,
        fulfilledCount = fulfilled,
        overdueCount = overdue,
        pendingCount = pending,
        disputedCount = disputed,
        dismissedCount = dismissed
    )

    @Test
    fun `no score or grade before any outcome is known`() {
        assertNull(createEntity(total = 0).accountabilityScore)
        assertNull(createEntity(total = 3, pending = 3).accountabilityGrade)
    }

    @Test
    fun `pending commitments do not count against someone`() {
        assertEquals(100, createEntity(total = 10, fulfilled = 2, pending = 8).accountabilityScore)
        assertEquals("A", createEntity(total = 10, fulfilled = 2, pending = 8).accountabilityGrade)
    }

    @Test
    fun `missed commitments lower the score and cost a penalty`() {
        assertEquals(35, createEntity(total = 10, fulfilled = 5, overdue = 5).accountabilityScore)
        assertEquals("F", createEntity(total = 10, fulfilled = 5, overdue = 5).accountabilityGrade)
        assertEquals(0, createEntity(total = 10, overdue = 10).accountabilityScore)
    }

    @Test
    fun `fulfillment rate`() {
        assertEquals(0.75, createEntity(total = 8, fulfilled = 6).fulfillmentRate, 0.001)
        assertEquals(0.0, createEntity(total = 0).fulfillmentRate, 0.001)
    }
}
