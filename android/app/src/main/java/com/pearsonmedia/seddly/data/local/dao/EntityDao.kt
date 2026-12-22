package com.pearsonmedia.seddly.data.local.dao

import androidx.room.Dao
import androidx.room.Insert
import androidx.room.Query
import androidx.room.Update
import com.pearsonmedia.seddly.data.local.entity.EntityProfile
import com.pearsonmedia.seddly.data.local.entity.EntityWithStats
import kotlinx.coroutines.flow.Flow

@Dao
interface EntityDao {

    @Query("SELECT * FROM entities WHERE deleted_at IS NULL ORDER BY name COLLATE NOCASE ASC")
    fun observeAll(): Flow<List<EntityProfile>>

    @Query("SELECT * FROM entities WHERE deleted_at IS NULL ORDER BY created_at ASC")
    suspend fun getAll(): List<EntityProfile>

    @Query("SELECT * FROM entities WHERE id = :id AND deleted_at IS NULL")
    suspend fun getById(id: String): EntityProfile?

    @Insert
    suspend fun insert(entity: EntityProfile)

    @Update
    suspend fun update(entity: EntityProfile)

    @Query("UPDATE entities SET deleted_at = :now, updated_at = :now, needs_sync = 1 WHERE id = :id")
    suspend fun softDelete(id: String, now: Long = System.currentTimeMillis())

    @Query("$STATS_SELECT WHERE e.id = :entityId AND e.deleted_at IS NULL GROUP BY e.id")
    fun observeWithStats(entityId: String): Flow<EntityWithStats?>

    @Query("$STATS_SELECT WHERE e.deleted_at IS NULL GROUP BY e.id ORDER BY totalCommitments DESC, e.name COLLATE NOCASE ASC")
    fun observeAllWithStats(): Flow<List<EntityWithStats>>

    @Query(
        """
        DELETE FROM entities WHERE deleted_at IS NOT NULL
        AND ((last_synced_at IS NULL AND deleted_at < :neverSyncedBefore) OR (needs_sync = 0 AND deleted_at < :syncedBefore))
        """
    )
    suspend fun purgeTombstones(neverSyncedBefore: Long, syncedBefore: Long): Int

    // Sync

    /** Includes tombstones. */
    @Query("SELECT * FROM entities WHERE id = :id")
    suspend fun getForSync(id: String): EntityProfile?

    @Query("SELECT * FROM entities WHERE needs_sync = 1 ORDER BY updated_at LIMIT :limit")
    suspend fun getDirty(limit: Int): List<EntityProfile>

    @Query("DELETE FROM entities WHERE id = :id")
    suspend fun hardDelete(id: String)

    /** Clears the flag only if the row was not edited while the request was in flight. */
    @Query(
        """
        UPDATE entities SET last_synced_at = :serverUpdatedAt,
            needs_sync = CASE WHEN updated_at = :sentUpdatedAt THEN 0 ELSE needs_sync END
        WHERE id = :id
        """
    )
    suspend fun markPushed(id: String, sentUpdatedAt: Long, serverUpdatedAt: Long)

    @Query("DELETE FROM entities WHERE last_synced_at IS NOT NULL AND needs_sync = 0")
    suspend fun deleteCleanSynced()

    @Query("SELECT * FROM entities WHERE last_synced_at IS NOT NULL")
    suspend fun getPreviouslySynced(): List<EntityProfile>

    companion object {
        private const val STATS_SELECT = """
            SELECT e.id, e.name,
                COUNT(c.id) AS totalCommitments,
                COALESCE(SUM(c.status = 'fulfilled'), 0) AS fulfilledCount,
                COALESCE(SUM(c.status = 'overdue'), 0) AS overdueCount,
                COALESCE(SUM(c.status = 'pending'), 0) AS pendingCount,
                COALESCE(SUM(c.status = 'disputed'), 0) AS disputedCount,
                COALESCE(SUM(c.status = 'dismissed'), 0) AS dismissedCount
            FROM entities e
            LEFT JOIN commitments c
                ON LOWER(e.name) = LOWER(c.entity_name) AND c.deleted_at IS NULL AND c.needs_review = 0
        """
    }
}
