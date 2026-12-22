package com.pearsonmedia.seddly.data.local.dao

import androidx.room.Dao
import androidx.room.Query
import androidx.room.Upsert
import com.pearsonmedia.seddly.data.local.entity.SyncCursor

@Dao
interface SyncCursorDao {
    @Query("SELECT * FROM sync_cursors WHERE table_name = :table")
    suspend fun get(table: String): SyncCursor?

    @Query("SELECT user_id FROM sync_cursors LIMIT 1")
    suspend fun lastUserId(): String?

    @Upsert
    suspend fun put(cursor: SyncCursor)

    @Query("DELETE FROM sync_cursors")
    suspend fun clear()
}
