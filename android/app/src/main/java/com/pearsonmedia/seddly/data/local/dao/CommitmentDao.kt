package com.pearsonmedia.seddly.data.local.dao

import androidx.room.ColumnInfo
import androidx.room.Dao
import androidx.room.Insert
import androidx.room.OnConflictStrategy
import androidx.room.Query
import androidx.room.Update
import com.pearsonmedia.seddly.data.local.entity.CommitmentEntity
import kotlinx.coroutines.flow.Flow

/** The columns the home-screen widget shows. */
data class WidgetRow(
    val id: String,
    @ColumnInfo(name = "entity_name") val entityName: String,
    val summary: String,
    val status: String,
    val deadline: Long?,
    @ColumnInfo(name = "snoozed_until") val snoozedUntil: Long? = null
)

/**
 * Every write a user makes goes through [com.pearsonmedia.seddly.data.repository.CommitmentRepository],
 * which also keeps reminders and the sync flag right.
 */
@Dao
interface CommitmentDao {

    @Query("SELECT * FROM commitments WHERE deleted_at IS NULL AND needs_review = 0 ORDER BY created_at DESC")
    fun observeAll(): Flow<List<CommitmentEntity>>

    @Query("SELECT * FROM commitments WHERE deleted_at IS NULL AND needs_review = 1 ORDER BY created_at DESC")
    fun observeNeedingReview(): Flow<List<CommitmentEntity>>

    @Query("SELECT COUNT(*) FROM commitments WHERE deleted_at IS NULL AND needs_review = 1")
    suspend fun countNeedingReview(): Int

    @Query("SELECT * FROM commitments WHERE id = :id AND deleted_at IS NULL")
    suspend fun getById(id: String): CommitmentEntity?

    @Query("SELECT * FROM commitments WHERE id = :id AND deleted_at IS NULL")
    fun observeById(id: String): Flow<CommitmentEntity?>

    @Query("SELECT id FROM commitments WHERE deleted_at IS NULL AND id LIKE :prefix || '%' LIMIT 2")
    suspend fun findIdsByPrefix(prefix: String): List<String>

    @Query("SELECT * FROM commitments WHERE deleted_at IS NULL")
    suspend fun getAllLive(): List<CommitmentEntity>

    @Insert(onConflict = OnConflictStrategy.ABORT)
    suspend fun insert(commitment: CommitmentEntity)

    @Update
    suspend fun update(commitment: CommitmentEntity)

    @Query(
        """
        SELECT COUNT(*) FROM commitments
        WHERE deleted_at IS NULL AND needs_review = 0 AND status NOT IN ('fulfilled', 'dismissed')
        """
    )
    suspend fun countActive(): Int

    /** Overdue first, then the nearest deadline, then those without one. */
    @Query(
        """
        SELECT id, entity_name, summary, status, deadline, snoozed_until FROM commitments
        WHERE deleted_at IS NULL AND needs_review = 0 AND status IN ('pending', 'overdue')
        ORDER BY CASE WHEN deadline IS NULL THEN 1 ELSE 0 END, deadline ASC, created_at DESC
        """
    )
    fun observeOpenForWidget(): Flow<List<WidgetRow>>

    @Query("SELECT * FROM commitments WHERE deleted_at IS NULL AND needs_review = 0 AND status IN ('pending', 'overdue') AND deadline IS NOT NULL")
    suspend fun getOpenWithDeadline(): List<CommitmentEntity>

    @Query("SELECT id FROM commitments")
    suspend fun getAllIds(): List<String>

    /**
     * Overdue follows from the deadline, so this leaves `updated_at` and
     * `needs_sync` alone. Otherwise a phone coming back online would push
     * "overdue" over a commitment another device had already fulfilled.
     */
    @Query("UPDATE commitments SET status = 'overdue' WHERE status = 'pending' AND deadline IS NOT NULL AND deadline < :cutoff AND deleted_at IS NULL")
    suspend fun markOverdue(cutoff: Long): Int

    /** Leaves the sync flag alone, because a snooze belongs to this device. */
    @Query("UPDATE commitments SET snoozed_until = :until WHERE id = :id AND deleted_at IS NULL")
    suspend fun setSnoozedUntil(id: String, until: Long?)

    /** Undo for a delete that has not reached the server; after that a deletion is final. */
    @Query("UPDATE commitments SET deleted_at = NULL, updated_at = MAX(:now, updated_at + 1) WHERE id = :id AND deleted_at IS NOT NULL AND needs_sync = 1")
    suspend fun restore(id: String, now: Long): Int

    @Query("SELECT screenshot_uri FROM commitments WHERE screenshot_uri IS NOT NULL AND deleted_at IS NULL")
    suspend fun getScreenshotUris(): List<String>

    /** Rows the server never saw go after a day; the rest once other devices had 30 days to see the deletion. */
    @Query(
        """
        DELETE FROM commitments WHERE deleted_at IS NOT NULL
        AND ((last_synced_at IS NULL AND deleted_at < :neverSyncedBefore) OR (needs_sync = 0 AND deleted_at < :syncedBefore))
        """
    )
    suspend fun purgeTombstones(neverSyncedBefore: Long, syncedBefore: Long): Int

    // Sync

    /** Includes tombstones. */
    @Query("SELECT * FROM commitments WHERE id = :id")
    suspend fun getForSync(id: String): CommitmentEntity?

    @Query("SELECT * FROM commitments WHERE needs_sync = 1 AND deleted_at IS NULL AND needs_review = 0 ORDER BY updated_at LIMIT :limit")
    suspend fun getDirty(limit: Int): List<CommitmentEntity>

    @Query("SELECT * FROM commitments WHERE needs_sync = 1 AND deleted_at IS NOT NULL ORDER BY updated_at LIMIT :limit")
    suspend fun getDirtyTombstones(limit: Int): List<CommitmentEntity>

    @Query("DELETE FROM commitments WHERE id = :id")
    suspend fun hardDelete(id: String)

    /** Clears the flag only if the row was not edited while the request was in flight. */
    @Query(
        """
        UPDATE commitments SET last_synced_at = :serverUpdatedAt,
            needs_sync = CASE WHEN updated_at = :sentUpdatedAt THEN 0 ELSE needs_sync END
        WHERE id = :id
        """
    )
    suspend fun markPushed(id: String, sentUpdatedAt: Long, serverUpdatedAt: Long)

    @Query("DELETE FROM commitments WHERE last_synced_at IS NOT NULL AND needs_sync = 0")
    suspend fun deleteCleanSynced()

    @Query("SELECT * FROM commitments WHERE last_synced_at IS NOT NULL")
    suspend fun getPreviouslySynced(): List<CommitmentEntity>
}
