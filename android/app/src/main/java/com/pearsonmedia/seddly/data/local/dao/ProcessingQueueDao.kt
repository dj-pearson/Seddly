package com.pearsonmedia.seddly.data.local.dao

import androidx.room.Dao
import androidx.room.Insert
import androidx.room.OnConflictStrategy
import androidx.room.Query
import androidx.room.Update
import com.pearsonmedia.seddly.data.local.entity.ProcessingQueueEntry
import kotlinx.coroutines.flow.Flow

@Dao
interface ProcessingQueueDao {

    @Query("SELECT * FROM processing_queue WHERE processing_status = 'pending' ORDER BY screenshot_date ASC LIMIT :limit")
    suspend fun getPending(limit: Int): List<ProcessingQueueEntry>

    @Query("SELECT COUNT(*) FROM processing_queue WHERE processing_status = 'pending'")
    suspend fun countPending(): Int

    @Query("SELECT COUNT(*) FROM processing_queue WHERE processing_status = 'awaiting_review'")
    suspend fun countAwaitingReview(): Int

    @Query("SELECT * FROM processing_queue WHERE id = :id")
    suspend fun getById(id: String): ProcessingQueueEntry?

    /** Items waiting for the user: read and ready, or failed and retryable by hand. */
    @Query("SELECT * FROM processing_queue WHERE processing_status IN ('awaiting_review', 'failed') ORDER BY screenshot_date DESC")
    fun observeNeedingUser(): Flow<List<ProcessingQueueEntry>>

    @Query("SELECT COUNT(*) FROM processing_queue WHERE processing_status IN ('pending', 'processing')")
    fun observeActiveCount(): Flow<Int>

    /** Returns -1 when this screenshot is already queued. */
    @Insert(onConflict = OnConflictStrategy.IGNORE)
    suspend fun insert(entry: ProcessingQueueEntry): Long

    @Update
    suspend fun update(entry: ProcessingQueueEntry)

    @Query("UPDATE processing_queue SET processing_status = :status WHERE id = :id")
    suspend fun updateStatus(id: String, status: String)

    /** A run killed half way leaves items in `processing`; only one worker runs at a time. */
    @Query("UPDATE processing_queue SET processing_status = 'pending' WHERE processing_status = 'processing'")
    suspend fun resetInterrupted(): Int

    @Query("UPDATE processing_queue SET processing_status = 'pending', attempt_count = 0, last_error = NULL WHERE id = :id AND processing_status = 'failed'")
    suspend fun retry(id: String)

    /** The recognised text of finished items is no longer needed; the row stays so the image is not queued again. */
    @Query("UPDATE processing_queue SET extracted_text = NULL WHERE processing_status IN ('completed', 'skipped')")
    suspend fun clearFinishedText()
}
