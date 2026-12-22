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
