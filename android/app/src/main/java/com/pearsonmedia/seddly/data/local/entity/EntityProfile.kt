package com.pearsonmedia.seddly.data.local.entity

import androidx.room.ColumnInfo
import androidx.room.Entity
import androidx.room.Index
import androidx.room.PrimaryKey
import java.util.UUID

/**
 * Room entity representing a person or organization that made commitments.
 * Mirrors the iOS LocalEntity SwiftData model.
 */
@Entity(
    tableName = "entities",
    indices = [
        // Not unique: a deleted profile keeps its row until the deletion has synced,
        // and two devices can each create the same name. Lookups go through EntityMatcher.
        Index(value = ["name"])
    ]
)
data class EntityProfile(
    @PrimaryKey
    val id: String = UUID.randomUUID().toString(),

    val name: String,

    @ColumnInfo(name = "created_at")
    val createdAt: Long = System.currentTimeMillis(),

    @ColumnInfo(name = "updated_at")
    val updatedAt: Long = System.currentTimeMillis(),

    @ColumnInfo(name = "deleted_at")
    val deletedAt: Long? = null,

    @ColumnInfo(name = "needs_sync", defaultValue = "1")
    val needsSync: Boolean = true,

    @ColumnInfo(name = "last_synced_at")
    val lastSyncedAt: Long? = null
)

/**
 * Aggregated entity stats computed from commitments.
 */
data class EntityWithStats(
    val id: String,
    val name: String,
    val totalCommitments: Int,
    val fulfilledCount: Int,
    val overdueCount: Int,
    val pendingCount: Int,
    val disputedCount: Int,
    val dismissedCount: Int
) {
    val fulfillmentRate: Double
        get() = if (totalCommitments > 0) fulfilledCount.toDouble() / totalCommitments else 0.0

    /**
     * Based only on commitments with a known outcome: pending ones are not
     * evidence either way. Null until at least one was kept or missed.
     */
    val accountabilityScore: Int?
        get() {
            val resolved = fulfilledCount + overdueCount
            if (resolved == 0) return null
            val base = fulfilledCount.toDouble() / resolved * 100
            val penalty = overdueCount.toDouble() / resolved * 30
            return (base - penalty).toInt().coerceIn(0, 100)
        }

    val accountabilityGrade: String?
        get() = accountabilityScore?.let {
            when {
                it >= 90 -> "A"
                it >= 80 -> "B"
                it >= 70 -> "C"
                it >= 60 -> "D"
                else -> "F"
            }
        }
}
