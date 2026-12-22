package com.pearsonmedia.seddly.data.repository

import androidx.room.withTransaction
import com.pearsonmedia.seddly.data.local.SeddlyDatabase
import com.pearsonmedia.seddly.data.local.entity.CommitmentEntity
import com.pearsonmedia.seddly.data.local.entity.CommitmentStatus
import com.pearsonmedia.seddly.data.local.entity.EntityProfile
import com.pearsonmedia.seddly.domain.DeadlineRules
import com.pearsonmedia.seddly.domain.EntityMatcher
import com.pearsonmedia.seddly.domain.SubscriptionTier
import com.pearsonmedia.seddly.domain.TierProvider
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.withContext
import java.util.concurrent.TimeUnit
import javax.inject.Inject
import javax.inject.Singleton

/** Keeps the alarms of one commitment in line with its current state. */
interface ReminderScheduler {
    suspend fun reconcile(commitment: CommitmentEntity)
    suspend fun cancel(commitmentId: String)
}

/** Asks for a sync soon. Does nothing unless the user is on Pro+ and signed in. */
fun interface SyncRequester {
    fun requestSync()
}

sealed interface SaveResult {
    data class Saved(val ids: List<String>) : SaveResult

    /** Nothing was saved: the free plan's active-commitment limit would be exceeded. */
    data class LimitReached(val limit: Int) : SaveResult
}

/**
 * The only path for user writes. Each one keeps the entity profile, the sync
 * flag, the overdue status and the reminders consistent.
 */
@Singleton
class CommitmentRepository @Inject constructor(
    private val database: SeddlyDatabase,
    private val tierProvider: TierProvider,
    private val reminders: ReminderScheduler,
    private val sync: SyncRequester
) {
    private val dao = database.commitmentDao()
    private val entityDao = database.entityDao()

    fun observeAll(): Flow<List<CommitmentEntity>> = dao.observeAll()
    fun observeNeedingReview(): Flow<List<CommitmentEntity>> = dao.observeNeedingReview()
    fun observeById(id: String): Flow<CommitmentEntity?> = dao.observeById(id)
    suspend fun getById(id: String): CommitmentEntity? = dao.getById(id)

    /** Resolves a full id or the shortened one in a share link. Null when missing or ambiguous. */
    suspend fun resolveId(idOrPrefix: String): String? = dao.findIdsByPrefix(idOrPrefix.lowercase()).singleOrNull()

    suspend fun create(commitment: CommitmentEntity): SaveResult = create(listOf(commitment))

    /** Saves all or none. Items flagged for review do not count towards the free limit yet. */
    suspend fun create(commitments: List<CommitmentEntity>): SaveResult = whole { insertAll(commitments) }

    private suspend fun insertAll(commitments: List<CommitmentEntity>): SaveResult {
        val limit = tierProvider.load().maxActiveCommitments
        val saved = database.withTransaction {
            val adding = commitments.count { !it.needsReview }
            if (adding > 0 && limit != Int.MAX_VALUE && dao.countActive() + adding > limit) return@withTransaction null
            commitments.map { commitment ->
                commitment.copy(
                    entityName = canonicalEntityName(commitment.entityName),
                    status = DeadlineRules.reconciledStatus(commitment.status, commitment.deadline),
                    needsSync = true
                ).also { dao.insert(it) }
            }
        } ?: return SaveResult.LimitReached(SubscriptionTier.FREE_ACTIVE_LIMIT)
        saved.forEach { reminders.reconcile(it) }
        sync.requestSync()
        return SaveResult.Saved(saved.map { it.id })
    }

    /** Applies [change] to the row as it is now, so a stale screen cannot overwrite newer fields. */
    suspend fun update(id: String, change: (CommitmentEntity) -> CommitmentEntity): Boolean = whole { change(id, change) }

    private suspend fun change(id: String, change: (CommitmentEntity) -> CommitmentEntity): Boolean {
        val updated = database.withTransaction {
            val current = dao.getById(id) ?: return@withTransaction null
            val changed = change(current)
            changed.copy(
                id = id,
                entityName = if (changed.entityName == current.entityName) current.entityName
                else canonicalEntityName(changed.entityName),
                status = DeadlineRules.reconciledStatus(changed.status, changed.deadline),
                fulfilledAt = when {
                    changed.status != CommitmentStatus.FULFILLED.value -> null
                    current.status == CommitmentStatus.FULFILLED.value -> current.fulfilledAt
                    // Undo brings the original time back.
                    else -> changed.fulfilledAt ?: System.currentTimeMillis()
                },
                snoozedUntil = changed.snoozedUntil?.takeIf { DeadlineRules.isOpen(changed.status) },
                updatedAt = nextVersion(current.updatedAt),
                needsSync = true
            ).also { dao.update(it) }
        } ?: return false
        reminders.reconcile(updated)
        sync.requestSync()
        return true
    }

    /** Reopening a finished commitment counts towards the free limit like a new one. */
    suspend fun updateStatus(id: String, status: CommitmentStatus): SaveResult {
        val current = dao.getById(id) ?: return SaveResult.Saved(emptyList())
        if (!isActive(current.status) && isActive(status.value) && !current.needsReview) {
            val limit = tierProvider.load().maxActiveCommitments
            if (limit != Int.MAX_VALUE && dao.countActive() >= limit) return SaveResult.LimitReached(limit)
        }
        update(id) { it.copy(status = status.value) }
        return SaveResult.Saved(listOf(id))
    }

    /** Puts back the status each row had. Never limited, because it was allowed before. */
    suspend fun undoStatus(previous: Collection<CommitmentEntity>) = previous.forEach { old ->
        update(old.id) { it.copy(status = old.status, fulfilledAt = old.fulfilledAt, snoozedUntil = old.snoozedUntil) }
    }

    /** Hides an open commitment until [until]. Its deadline and reminders stay. Null shows it again. */
    suspend fun snooze(id: String, until: Long?) = dao.setSnoozedUntil(id, until)

    /** Everything stored, including what the plan or the review queue hides. */
    suspend fun getAll(): List<CommitmentEntity> = dao.getAllLive()

    /** Moves a medium-confidence item into the ledger. */
    suspend fun keepReviewed(id: String): SaveResult {
        val limit = tierProvider.load().maxActiveCommitments
        if (limit != Int.MAX_VALUE && dao.countActive() >= limit) return SaveResult.LimitReached(limit)
        update(id) { it.copy(needsReview = false) }
        return SaveResult.Saved(listOf(id))
    }

    suspend fun delete(id: String) = whole {
        val deleted = database.withTransaction {
            val current = dao.getById(id) ?: return@withTransaction false
            val now = nextVersion(current.updatedAt)
            // Leaving review lets the deletion sync if the row ever reached the server.
            dao.update(current.copy(deletedAt = now, updatedAt = now, needsSync = true, needsReview = false))
            true
        }
        if (deleted) {
            reminders.cancel(id)
            sync.requestSync()
        }
    }

    /** Undoes a recent delete. False once the deletion has reached the server. */
    suspend fun restore(id: String): Boolean = whole {
        val isRestored = dao.restore(id, System.currentTimeMillis()) > 0
        if (isRestored) {
            dao.getById(id)?.let { reminders.reconcile(it) }
            sync.requestSync()
        }
        isRestored
    }

    suspend fun refreshOverdue(): Int = dao.markOverdue(DeadlineRules.overdueCutoff())

    suspend fun purgeTombstones(now: Long = System.currentTimeMillis()) {
        val day = now - TimeUnit.DAYS.toMillis(1)
        val month = now - TimeUnit.DAYS.toMillis(30)
        // For someone who syncs, "never sent" may only mean that the answer got lost.
        val neverSent = if (database.syncCursorDao().lastUserId() == null) day else month
        dao.purgeTombstones(neverSent, month)
        entityDao.purgeTombstones(neverSent, month)
    }

    /** Name of the matching profile, creating it when there is none. */
    private suspend fun canonicalEntityName(name: String): String {
        val trimmed = name.trim()
        val key = EntityMatcher.key(trimmed)
        entityDao.getAll().firstOrNull { EntityMatcher.key(it.name) == key }?.let { return it.name }
        entityDao.insert(EntityProfile(name = trimmed))
        return trimmed
    }

    /** A write that has begun finishes with its reminders, even if the screen that asked for it closes. */
    private suspend fun <T> whole(write: suspend () -> T): T = withContext(NonCancellable) { write() }

    private fun isActive(status: String) =
        status != CommitmentStatus.FULFILLED.value && status != CommitmentStatus.DISMISSED.value

    // Strictly increasing, so a push in flight can always tell whether the row changed.
    private fun nextVersion(previous: Long): Long = maxOf(System.currentTimeMillis(), previous + 1)
}
