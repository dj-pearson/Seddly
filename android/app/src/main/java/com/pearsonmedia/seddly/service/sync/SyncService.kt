package com.pearsonmedia.seddly.service.sync

import androidx.room.withTransaction
import com.pearsonmedia.seddly.data.local.SeddlyDatabase
import com.pearsonmedia.seddly.data.local.entity.AuditEventType
import com.pearsonmedia.seddly.data.local.entity.CommitmentEntity
import com.pearsonmedia.seddly.data.local.entity.EntityProfile
import com.pearsonmedia.seddly.data.local.entity.PrivacyAuditEntry
import com.pearsonmedia.seddly.data.local.entity.SyncCursor
import com.pearsonmedia.seddly.data.remote.ApiResult
import com.pearsonmedia.seddly.data.remote.BackendConfig
import com.pearsonmedia.seddly.data.remote.ServiceFailure
import com.pearsonmedia.seddly.data.remote.SupabaseClient
import com.pearsonmedia.seddly.data.remote.WireDate
import com.pearsonmedia.seddly.data.repository.ReminderScheduler
import com.pearsonmedia.seddly.data.settings.AppSettings
import com.pearsonmedia.seddly.domain.DeadlineRules
import com.pearsonmedia.seddly.domain.EntityMatcher
import com.pearsonmedia.seddly.domain.TierProvider
import com.pearsonmedia.seddly.service.auth.AuthService
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.KSerializer
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.put
import java.util.UUID
import javax.inject.Inject
import javax.inject.Singleton

sealed interface SyncResult {
    /** Rows actually changed on this device, and rows accepted by the server. */
    data class Success(val merged: Int, val pushed: Int) : SyncResult

    /** No Google account, or not Pro+ and no deletion left to send. */
    data object NotEligible : SyncResult

    /** [merged] and [pushed] still count: finished pages and batches are kept. */
    data class Failed(val reason: ServiceFailure, val retryAfterSeconds: Long?, val merged: Int, val pushed: Int) : SyncResult
}

/** What decides a merge, reduced from a local row. */
internal data class LocalState(
    val isDirty: Boolean,
    val updatedAt: Long,
    val lastSyncedAt: Long?,
    val isDeleted: Boolean
)

internal enum class MergeDecision { INSERT, TAKE_REMOTE, DELETE_LOCAL, IGNORE }

internal fun decideMerge(local: LocalState?, remote: SyncRecord): MergeDecision = when {
    // Deletion is final in both directions.
    remote.deletedAt != null -> if (local == null) MergeDecision.IGNORE else MergeDecision.DELETE_LOCAL
    local == null -> MergeDecision.INSERT
    local.isDeleted -> MergeDecision.IGNORE
    // A version this device already pushed or merged carries no news, even if its
    // server stamp is later than an edit made while it was in flight.
    local.lastSyncedAt != null && remote.serverUpdatedAt <= local.lastSyncedAt -> MergeDecision.IGNORE
    local.isDirty && local.updatedAt > remote.serverUpdatedAt -> MergeDecision.IGNORE
    else -> MergeDecision.TAKE_REMOTE
}

/**
 * Two-way sync with PostgREST, following the Sync section of
 * docs/BACKEND_CONTRACT.md. Pull comes first so a push never overwrites a
 * newer remote version it has not seen.
 */
@Singleton
class SyncService @Inject constructor(
    private val database: SeddlyDatabase,
    private val client: SupabaseClient,
    private val auth: AuthService,
    private val tier: TierProvider,
    private val config: BackendConfig,
    private val settings: AppSettings,
    private val reminders: ReminderScheduler
) {
    private val commitments = database.commitmentDao()
    private val entities = database.entityDao()
    private val cursors = database.syncCursorDao()
    private val running = Mutex()

    private class Stop(val failure: ApiResult.Failure) : Exception()

    suspend fun sync(): SyncResult = running.withLock {
        val user = auth.load()
        if (user == null || user.isAnonymous) return SyncResult.NotEligible
        if (!tier.load().isSyncEnabled) return sendDeletionsAfterLapse(user.userId)

        val commitmentSync = CommitmentSync()
        val entitySync = EntitySync()
        var merged = 0
        var pushed = 0
        val outcome = try {
            prepareFor(user.userId)
            pull(commitmentSync, user.userId) { merged += it }
            pull(entitySync, user.userId) { merged += it }
            // After the rows, or one purged in between would be missed.
            merged += pullPurged(listOf(commitmentSync, entitySync), user.userId)
            pushDeletions(commitmentSync, user.userId) { pushed += it }
            pushDeletions(entitySync, user.userId) { pushed += it }
            push(commitmentSync, user.userId) { pushed += it }
            push(entitySync, user.userId) { pushed += it }
            settings.setLastSyncAt(System.currentTimeMillis())
            SyncResult.Success(merged, pushed)
        } catch (stop: Stop) {
            SyncResult.Failed(stop.failure.reason, stop.failure.retryAfterSeconds, merged, pushed)
        } finally {
            // Also when a newer request replaces this one: the cursor has moved
            // on, so the next sync would not see these rows as changed again.
            withContext(NonCancellable) {
                commitments.markOverdue(DeadlineRules.overdueCutoff())
                commitmentSync.changedIds.forEach { id ->
                    commitments.getById(id)?.let { reminders.reconcile(it) } ?: reminders.cancel(id)
                }
            }
        }
        outcome
    }

    /**
     * Someone who stopped paying must still be able to remove what they synced
     * before. The server accepts deletions then, and nothing else.
     */
    private suspend fun sendDeletionsAfterLapse(userId: String): SyncResult {
        // Rows of an account that is no longer signed in cannot be deleted with this token.
        if (cursors.lastUserId() != userId) return SyncResult.NotEligible
        var pushed = 0
        return try {
            pushDeletions(CommitmentSync(), userId) { pushed += it }
            pushDeletions(EntitySync(), userId) { pushed += it }
            if (pushed == 0) SyncResult.NotEligible else SyncResult.Success(merged = 0, pushed = pushed)
        } catch (stop: Stop) {
            SyncResult.Failed(stop.failure.reason, stop.failure.retryAfterSeconds, merged = 0, pushed = pushed)
        }
    }

    /**
     * On the first sync every row is already dirty. When a different account
     * signs in, rows that live in the previous account stay there: clean ones
     * leave this device, and unsynced edits continue as new rows.
     */
    private suspend fun prepareFor(userId: String) {
        val previous = cursors.lastUserId()
        if (previous == userId) return
        if (previous == null) return remember(userId)
        val affected = commitments.getPreviouslySynced().map { it.id }
        val renewed = mutableListOf<CommitmentEntity>()
        database.withTransaction {
            commitments.deleteCleanSynced()
            commitments.getPreviouslySynced().forEach { row ->
                commitments.hardDelete(row.id)
                if (row.deletedAt == null) {
                    renewed += row.copy(id = UUID.randomUUID().toString(), lastSyncedAt = null, needsSync = true)
                }
            }
            renewed.forEach { commitments.insert(it) }
            entities.deleteCleanSynced()
            entities.getPreviouslySynced().forEach { row ->
                entities.hardDelete(row.id)
                if (row.deletedAt == null) {
                    entities.insert(row.copy(id = UUID.randomUUID().toString(), lastSyncedAt = null, needsSync = true))
                }
            }
            cursors.clear()
            remember(userId)
        }
        affected.forEach { reminders.cancel(it) }
        renewed.forEach { reminders.reconcile(it) }
    }

    /** Before anything is pushed, so the rows of an account that had none to pull are still known as its own. */
    private suspend fun remember(userId: String) = cursors.put(SyncCursor("commitments", userId, NEVER))

    private suspend fun <L : Any, R : SyncRecord> pull(table: TableSync<L, R>, userId: String, onMerged: (Int) -> Unit) {
        val start = cursors.get(table.name)?.updatedAt?.takeIf { it != NEVER }
        var after: R? = null
        do {
            val query = buildList {
                add("select" to "*")
                add("order" to "updated_at.asc,id.asc")
                add("limit" to PAGE_SIZE.toString())
                val last = after
                if (last != null) {
                    // Continue exactly after the last row, using the server's own
                    // text: milliseconds would drop its microseconds.
                    val at = "\"${last.updatedAt}\""
                    add("or" to "(updated_at.gt.$at,and(updated_at.eq.$at,id.gt.${last.id}))")
                } else if (start != null) {
                    // Re-reads a minute so rows committed out of order are not missed.
                    add("updated_at" to "gt.${WireDate.format(start - CURSOR_OVERLAP_MS)}")
                }
            }
            val page = request(userId, table.name, table.serializer, "GET", query)
            if (page.isNotEmpty()) {
                onMerged(
                    storeAs(userId) {
                        val changed = page.count { table.merge(it) }
                        val newest = page.maxOf { it.serverUpdatedAt }
                        cursors.put(SyncCursor(table.name, userId, maxOf(start ?: newest, newest)))
                        changed
                    }
                )
                after = page.last()
            }
        } while (page.size == PAGE_SIZE)
    }

    /**
     * Deletes rows the server removed for good, 30 days after they were deleted.
     * They no longer appear in a pull, so a device that was away would keep them.
     */
    private suspend fun pullPurged(tables: List<TableSync<*, *>>, userId: String): Int {
        // Its own cursor, so that a failure here is made up for by the next sync
        // even though the rows themselves have moved on.
        val start = cursors.get(PURGED)?.updatedAt
        var after: PurgedId? = null
        var deleted = 0
        do {
            val query = buildList {
                add("kind" to tables.joinToString(",", "in.(", ")") { it.name })
                add("select" to "kind,id,deleted_at")
                add("order" to "deleted_at.asc,id.asc")
                add("limit" to PAGE_SIZE.toString())
                val last = after
                if (last != null) {
                    val at = "\"${last.deletedAt}\""
                    add("or" to "(deleted_at.gt.$at,and(deleted_at.eq.$at,id.gt.${last.id}))")
                } else if (start != null) {
                    add("deleted_at" to "gt.${WireDate.format(start - CURSOR_OVERLAP_MS)}")
                }
            }
            val page = request(userId, PURGED, PurgedId.serializer(), "GET", query)
            deleted += storeAs(userId) { page.count { gone -> tables.first { it.name == gone.kind }.purge(gone.id) } }
            after = page.lastOrNull()
        } while (page.size == PAGE_SIZE)
        // Everything deleted up to here has now been seen, either as a tombstone or as a purged id.
        val seen = tables.map { cursors.get(it.name)?.updatedAt?.takeIf { at -> at != NEVER } }
        if (null !in seen) cursors.put(SyncCursor(PURGED, userId, seen.filterNotNull().min()))
        return deleted
    }

    private suspend fun <L : Any, R : SyncRecord> push(table: TableSync<L, R>, userId: String, onPushed: (Int) -> Unit) {
        while (true) {
            val batch = table.dirty(PUSH_BATCH_SIZE).associateBy { table.id(it) }
            if (batch.isEmpty()) return
            val body = table.encode(batch.values)
            val saved = try {
                request(
                    userId, table.name, table.serializer, "POST",
                    query = listOf("on_conflict" to "id"),
                    body = body,
                    headers = mapOf("Prefer" to "resolution=merge-duplicates,return=representation")
                )
            } catch (stop: Stop) {
                val taken = stop.failure.takenId?.takeIf { it in batch } ?: throw stop
                storeAs(userId) { table.renew(taken) }
                continue
            }.filter { it.id in batch }.associateBy { it.id }
            storeAs(userId) {
                batch.forEach { (id, row) ->
                    // The server leaves out an id it has already purged.
                    saved[id]?.let { table.settle(row, it) } ?: table.purge(id)
                }
            }
            onPushed(saved.size)
            audit(batch.size, body.length)
        }
    }

    /** Deletions go on their own, because an upsert is refused once Pro+ has ended. */
    private suspend fun <L : Any, R : SyncRecord> pushDeletions(table: TableSync<L, R>, userId: String, onPushed: (Int) -> Unit) {
        while (true) {
            val batch = table.tombstones(PUSH_BATCH_SIZE)
            if (batch.isEmpty()) return
            // The server stamps its own time, so one value serves the whole batch.
            val body = buildJsonObject { put("deleted_at", WireDate.format(System.currentTimeMillis())) }.toString()
            val deleted = request(
                userId, table.name, table.serializer, "PATCH",
                query = listOf("id" to batch.joinToString(",", "in.(", ")") { table.id(it) }),
                body = body,
                headers = mapOf("Prefer" to "return=representation")
            ).associateBy { it.id }
            storeAs(userId) {
                batch.forEach { row ->
                    // A row the server does not return was never there or is purged, so nothing is left to delete.
                    deleted[table.id(row)]?.let { table.settle(row, it) } ?: table.purge(table.id(row))
                }
            }
            onPushed(batch.size)
            audit(batch.size, body.length)
        }
    }

    private suspend fun audit(rows: Int, length: Int) = database.privacyAuditDao().insert(
        PrivacyAuditEntry(
            eventType = AuditEventType.CLOUD_SYNC.value,
            destination = config.supabaseUrl,
            itemCount = rows,
            textLengthSent = length
        )
    )

    /**
     * Keeps what the server answered only while [userId] is signed in. "Delete All
     * Data" and a new account both change that before they touch the rows, so an
     * answer still on its way cannot bring anything back.
     */
    private suspend fun <T> storeAs(userId: String, store: suspend () -> T): T = database.withTransaction {
        if (!auth.isStill(userId)) throw Stop(ApiResult.Failure(ServiceFailure.SIGNED_OUT))
        store()
    }

    private suspend fun <T : ServerStamped> request(
        userId: String,
        table: String,
        serializer: KSerializer<T>,
        method: String,
        query: List<Pair<String, String>>,
        body: String? = null,
        headers: Map<String, String> = emptyMap()
    ): List<T> {
        val response = auth.authorized(userId) { token ->
            client.send(method, "rest/v1/$table", token, body, query, headers)
        }
        val records = when (response) {
            is ApiResult.Failure -> response
            is ApiResult.Success -> SupabaseClient.decode(response.value) { text ->
                // Checked here, so a row with a missing or broken date is a clear failure.
                decodeFromString(ListSerializer(serializer), text).onEach { it.checkDates() }
            }
        }
        return when (records) {
            is ApiResult.Success -> records.value
            is ApiResult.Failure -> throw Stop(records)
        }
    }

    /** The table-specific half of sync. [L] is the local row, [R] the server row. */
    private abstract class TableSync<L : Any, R : SyncRecord>(val name: String, val serializer: KSerializer<R>) {
        abstract fun id(row: L): String
        abstract fun record(row: L): R
        abstract suspend fun dirty(limit: Int): List<L>
        abstract suspend fun tombstones(limit: Int): List<L>

        /** Returns whether anything changed locally. */
        abstract suspend fun merge(remote: R): Boolean
        abstract suspend fun settle(sent: L, saved: R)

        /** Removes a row the server will never accept again. Returns whether it was here. */
        abstract suspend fun purge(id: String): Boolean

        /** Gives a row a new id, because the old one belongs to another account. */
        abstract suspend fun renew(id: String)

        /** `updated_at` belongs to the server and is never sent. */
        fun encode(rows: Collection<L>): String = rows.map { row ->
            JsonObject(SupabaseClient.json.encodeToJsonElement(serializer, record(row)).jsonObject - "updated_at")
        }.let { SupabaseClient.json.encodeToString(it) }
    }

    private inner class CommitmentSync : TableSync<CommitmentEntity, CommitmentRecord>("commitments", CommitmentRecord.serializer()) {
        /** Rows whose reminders must be brought in line afterwards. */
        val changedIds = mutableSetOf<String>()

        override fun id(row: CommitmentEntity) = row.id
        override fun record(row: CommitmentEntity) = CommitmentRecord.from(row)
        override suspend fun dirty(limit: Int) = commitments.getDirty(limit)
        override suspend fun tombstones(limit: Int) = commitments.getDirtyTombstones(limit)

        override suspend fun merge(remote: CommitmentRecord): Boolean {
            val local = commitments.getForSync(remote.id)
            val state = local?.let { LocalState(it.needsSync, it.updatedAt, it.lastSyncedAt, it.deletedAt != null) }
            when (decideMerge(state, remote)) {
                MergeDecision.IGNORE -> return false
                MergeDecision.INSERT -> commitments.insert(remote.toEntity())
                MergeDecision.TAKE_REMOTE -> commitments.update(remote.applyTo(checkNotNull(local)))
                MergeDecision.DELETE_LOCAL -> commitments.hardDelete(remote.id)
            }
            changedIds += remote.id
            return true
        }

        override suspend fun settle(sent: CommitmentEntity, saved: CommitmentRecord) {
            // The server keeps a tombstone another device wrote and returns it here.
            if (saved.deletedAt != null && sent.deletedAt == null) {
                commitments.hardDelete(sent.id)
                changedIds += sent.id
            } else {
                commitments.markPushed(sent.id, sent.updatedAt, saved.serverUpdatedAt)
            }
        }

        override suspend fun purge(id: String): Boolean {
            if (commitments.getForSync(id) == null) return false
            commitments.hardDelete(id)
            changedIds += id
            return true
        }

        override suspend fun renew(id: String) {
            val row = commitments.getForSync(id) ?: return
            val renewed = row.copy(id = UUID.randomUUID().toString(), lastSyncedAt = null, needsSync = true)
            commitments.hardDelete(id)
            commitments.insert(renewed)
            changedIds += listOf(id, renewed.id)
        }
    }

    private inner class EntitySync : TableSync<EntityProfile, EntityRecord>("entities", EntityRecord.serializer()) {
        override fun id(row: EntityProfile) = row.id
        override fun record(row: EntityProfile) = EntityRecord.from(row)
        override suspend fun dirty(limit: Int) = entities.getDirty(limit)
        override suspend fun tombstones(limit: Int) = entities.getDirtyTombstones(limit)

        override suspend fun merge(remote: EntityRecord): Boolean {
            val local = entities.getForSync(remote.id)
            val state = local?.let { LocalState(it.needsSync, it.updatedAt, it.lastSyncedAt, it.deletedAt != null) }
            when (decideMerge(state, remote)) {
                MergeDecision.IGNORE -> return false
                MergeDecision.INSERT -> {
                    // Two devices created the same person before syncing. Keeping
                    // the server's row lets later edits converge on one id.
                    val key = EntityMatcher.key(remote.name)
                    entities.getAll()
                        .filter { it.lastSyncedAt == null && EntityMatcher.key(it.name) == key }
                        .forEach { entities.hardDelete(it.id) }
                    entities.insert(remote.toEntity())
                }
                MergeDecision.TAKE_REMOTE -> entities.update(remote.toEntity())
                MergeDecision.DELETE_LOCAL -> entities.hardDelete(remote.id)
            }
            return true
        }

        override suspend fun settle(sent: EntityProfile, saved: EntityRecord) {
            if (saved.deletedAt != null && sent.deletedAt == null) entities.hardDelete(sent.id)
            else entities.markPushed(sent.id, sent.updatedAt, saved.serverUpdatedAt)
        }

        override suspend fun purge(id: String): Boolean {
            if (entities.getForSync(id) == null) return false
            entities.hardDelete(id)
            return true
        }

        override suspend fun renew(id: String) {
            val row = entities.getForSync(id) ?: return
            entities.hardDelete(id)
            entities.insert(row.copy(id = UUID.randomUUID().toString(), lastSyncedAt = null, needsSync = true))
        }
    }

    companion object {
        const val PAGE_SIZE = 500
        const val PUSH_BATCH_SIZE = 100
        private const val NEVER = 0L
        private const val PURGED = "purged_ids"
        const val CURSOR_OVERLAP_MS = 60_000L
    }
}
