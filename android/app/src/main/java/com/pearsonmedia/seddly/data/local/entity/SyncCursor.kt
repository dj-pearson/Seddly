package com.pearsonmedia.seddly.data.local.entity

import androidx.room.ColumnInfo
import androidx.room.Entity
import androidx.room.PrimaryKey

/**
 * How far a server table has been merged, and for which account. Kept in the
 * database so it commits in the same transaction as the rows it describes.
 */
@Entity(tableName = "sync_cursors")
data class SyncCursor(
    @PrimaryKey
    @ColumnInfo(name = "table_name")
    val tableName: String,

    @ColumnInfo(name = "user_id")
    val userId: String,

    @ColumnInfo(name = "updated_at")
    val updatedAt: Long
)
