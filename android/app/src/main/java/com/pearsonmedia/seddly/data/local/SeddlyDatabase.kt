package com.pearsonmedia.seddly.data.local

import androidx.room.AutoMigration
import androidx.room.Database
import androidx.room.DeleteColumn
import androidx.room.RoomDatabase
import androidx.room.migration.AutoMigrationSpec
import com.pearsonmedia.seddly.data.local.dao.CommitmentDao
import com.pearsonmedia.seddly.data.local.dao.EntityDao
import com.pearsonmedia.seddly.data.local.dao.PrivacyAuditDao
import com.pearsonmedia.seddly.data.local.dao.ProcessingQueueDao
import com.pearsonmedia.seddly.data.local.dao.SyncCursorDao
import com.pearsonmedia.seddly.data.local.entity.CommitmentEntity
import com.pearsonmedia.seddly.data.local.entity.EntityProfile
import com.pearsonmedia.seddly.data.local.entity.PrivacyAuditEntry
import com.pearsonmedia.seddly.data.local.entity.ProcessingQueueEntry
import com.pearsonmedia.seddly.data.local.entity.SyncCursor

@Database(
    entities = [
        CommitmentEntity::class,
        EntityProfile::class,
        ProcessingQueueEntry::class,
        PrivacyAuditEntry::class,
        SyncCursor::class
    ],
    version = 2,
    autoMigrations = [AutoMigration(from = 1, to = 2, spec = SeddlyDatabase.To2::class)],
    exportSchema = true
)
abstract class SeddlyDatabase : RoomDatabase() {
    abstract fun commitmentDao(): CommitmentDao
    abstract fun entityDao(): EntityDao
    abstract fun processingQueueDao(): ProcessingQueueDao
    abstract fun privacyAuditDao(): PrivacyAuditDao
    abstract fun syncCursorDao(): SyncCursorDao

    /** Adds snoozing and item counts in the log of what was sent; drops columns nothing used. */
    @DeleteColumn.Entries(
        DeleteColumn(tableName = "commitments", columnName = "calendar_event_id"),
        DeleteColumn(tableName = "privacy_audit_log", columnName = "data_summary"),
        DeleteColumn(tableName = "privacy_audit_log", columnName = "commitment_id")
    )
    class To2 : AutoMigrationSpec

    companion object {
        const val DATABASE_NAME = "seddly_db"
    }
}
