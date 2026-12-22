package com.pearsonmedia.seddly.ui.screens.ledger

import com.pearsonmedia.seddly.data.local.entity.CommitmentEntity
import com.pearsonmedia.seddly.data.local.entity.CommitmentStatus
import com.pearsonmedia.seddly.domain.DeadlineRules
import java.time.LocalDate
import java.time.ZoneId
import java.time.temporal.ChronoUnit

/** Figures for the header, counted in the user's own calendar days. */
data class LedgerStats(
    val openCount: Int = 0,
    val fulfilledThisWeek: Int = 0,
    val activeThisWeek: Int = 0,
    val streakDays: Int = 0,
    /** Fulfilled per day, oldest first, today last. */
    val weekly: List<Int> = List(7) { 0 }
) {
    companion object {
        fun from(
            commitments: List<CommitmentEntity>,
            now: Long = System.currentTimeMillis(),
            zone: ZoneId = ZoneId.systemDefault()
        ): LedgerStats {
            val today = DeadlineRules.toLocalDate(now, zone)
            val weekStart = today.minusDays(6)
            val fulfilled = commitments.filter { it.status == CommitmentStatus.FULFILLED.value }
                .map { DeadlineRules.toLocalDate(it.fulfilledAt ?: it.updatedAt, zone) }
            val weekly = IntArray(7)
            fulfilled.filter { it in weekStart..today }.forEach { weekly[ChronoUnit.DAYS.between(weekStart, it).toInt()]++ }
            return LedgerStats(
                openCount = commitments.count { DeadlineRules.isOpen(it.status) },
                fulfilledThisWeek = weekly.sum(),
                activeThisWeek = weekly.sum() + commitments.count {
                    it.status != CommitmentStatus.FULFILLED.value && DeadlineRules.toLocalDate(it.updatedAt, zone) >= weekStart
                },
                streakDays = streak(fulfilled.toSet(), today),
                weekly = weekly.toList()
            )
        }

        /** Consecutive days up to today. A streak is still alive if today has nothing yet. */
        private fun streak(days: Set<LocalDate>, today: LocalDate): Int {
            var day = if (today in days) today else today.minusDays(1)
            var count = 0
            while (day in days) {
                count++
                day = day.minusDays(1)
            }
            return count
        }
    }
}
