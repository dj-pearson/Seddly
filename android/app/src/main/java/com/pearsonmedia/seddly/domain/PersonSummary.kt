package com.pearsonmedia.seddly.domain

import com.pearsonmedia.seddly.data.local.entity.CommitmentEntity
import com.pearsonmedia.seddly.data.local.entity.CommitmentStatus
import com.pearsonmedia.seddly.data.local.entity.EntityProfile
import java.time.ZoneId
import java.time.temporal.ChronoUnit
import kotlin.math.roundToInt

/** What someone promised and what came of it. */
data class PersonSummary(
    val id: String,
    val name: String,
    /** Newest first. */
    val commitments: List<CommitmentEntity>
) {
    private fun count(status: CommitmentStatus) = commitments.count { it.status == status.value }

    val total: Int get() = commitments.size
    val fulfilledCount: Int get() = count(CommitmentStatus.FULFILLED)
    val overdueCount: Int get() = count(CommitmentStatus.OVERDUE)
    val openCount: Int get() = overdueCount + count(CommitmentStatus.PENDING)

    /** Kept or missed. Open, disputed and dismissed ones prove nothing either way. */
    val resolvedCount: Int get() = fulfilledCount + overdueCount

    /** Share of resolved commitments that were kept, in percent. Null until one is resolved. */
    val fulfilmentRate: Int? get() = if (resolvedCount == 0) null else (fulfilledCount * 100.0 / resolvedCount).roundToInt()

    /** Whole days from recording a commitment to marking it fulfilled. */
    fun averageDaysToFulfil(zone: ZoneId = ZoneId.systemDefault()): Int? = commitments
        .filter { it.status == CommitmentStatus.FULFILLED.value && it.fulfilledAt != null }
        .map {
            ChronoUnit.DAYS.between(DeadlineRules.toLocalDate(it.createdAt, zone), DeadlineRules.toLocalDate(it.fulfilledAt!!, zone)).coerceAtLeast(0)
        }
        .takeIf { it.isNotEmpty() }?.average()?.roundToInt()

    companion object {
        /** People with at least one commitment. Names are matched in Kotlin because SQLite only folds ASCII letters. */
        fun of(profiles: List<EntityProfile>, commitments: List<CommitmentEntity>): List<PersonSummary> {
            val byKey = commitments.sortedByDescending { it.createdAt }.groupBy { EntityMatcher.key(it.entityName) }
            return profiles.distinctBy { EntityMatcher.key(it.name) }.mapNotNull { profile ->
                byKey[EntityMatcher.key(profile.name)]?.let { PersonSummary(profile.id, profile.name, it) }
            }
        }
    }
}
