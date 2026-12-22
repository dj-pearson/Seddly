package com.pearsonmedia.seddly.domain

import com.pearsonmedia.seddly.data.local.entity.CommitmentEntity
import com.pearsonmedia.seddly.data.local.entity.CommitmentStatus
import java.time.ZoneId

/**
 * The history a plan shows. Older finished commitments are hidden, never
 * deleted, and stay in exports. Anything still active is always shown: it
 * counts towards the free limit, so people must be able to reach and close it.
 */
data class History(val shown: List<CommitmentEntity>, val hiddenCount: Int) {
    companion object {
        fun of(
            commitments: List<CommitmentEntity>,
            tier: SubscriptionTier,
            now: Long = System.currentTimeMillis(),
            zone: ZoneId = ZoneId.systemDefault()
        ): History {
            val days = tier.historyDays ?: return History(commitments, 0)
            val cutoff = DeadlineRules.toLocalDate(now, zone).minusDays(days.toLong()).atStartOfDay(zone).toInstant().toEpochMilli()
            val finished = setOf(CommitmentStatus.FULFILLED.value, CommitmentStatus.DISMISSED.value)
            val shown = commitments.filter { it.createdAt >= cutoff || it.status !in finished }
            return History(shown, commitments.size - shown.size)
        }
    }
}
