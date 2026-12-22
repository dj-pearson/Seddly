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
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.KSerializer
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import java.util.UUID
import javax.inject.Inject
import javax.inject.Singleton

sealed interface SyncResult {
    /** Rows actually changed on this device, and rows accepted by the server. */
    data class Success(val merged: Int, val pushed: Int) : SyncResult

    /** Not Pro+, or no Google account: there is nothing to sync with. */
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
        if (!tier.load().isSyncEnabled || user == null || user.isAnonymous) return SyncResult.NotEligible

        val commitmentSync = CommitmentSync()
        val entitySync = EntitySync()
        var merged = 0
        var pushed = 0
        val outcome = try {
            prepareFor(user.userId)
            pull(commitmentSync, user.userId) { merged += it }
            pull(entitySync, user.userId) { merged += it }
            push(commitmentSync) { pushed += it }
            push(entitySync) { pushed += it }
            settings.setLastSyncAt(System.currentTimeMillis())
            SyncResult.Success(merged, pushed)
        } catch (stop: Stop) {
            SyncResult.Failed(stop.failure.reason, stop.failure.retryAfterSeconds, merged, pushed)
        }
        commitments.markOverdue(DeadlineRules.overdueCutoff())
        commitmentSync.changedIds.forEach { id ->
            commitments.getById(id)?.let { reminders.reconcile(it) } ?: reminders.cancel(id)
        }
        outcome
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
                    // Re-reads a few seconds so rows committed out of order are not missed.
                    add("updated_at" to "gt.${WireDate.format(start - CURSOR_OVERLAP_MS)}")
                }
            }
            val page = request(table, "GET", query)
            if (page.isNotEmpty()) {
                onMerged(
                    database.withTransaction {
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

    private suspend fun <L : Any, R : SyncRecord> push(table: TableSync<L, R>, onPushed: (Int) -> Unit) {
        while (true) {
            val batch = table.dirty(PUSH_BATCH_SIZE).associateBy { table.id(it) }
            if (batch.isEmpty()) return
            val body = table.encode(batch.values)
            val saved = request(
                table, "POST",
                query = listOf("on_conflict" to "id"),
                body = body,
                headers = mapOf("Prefer" to "resolution=merge-duplicates,return=representation")
            ).filter { it.id in batch }
            // Without this a server that returned nothing would loop for ever.
            if (saved.isEmpty()) throw Stop(ApiResult.Failure(ServiceFailure.BAD_RESPONSE))
            database.withTransaction { saved.forEach { table.settle(batch.getValue(it.id), it) } }
            onPushed(saved.size)
            database.privacyAuditDao().insert(
                PrivacyAuditEntry(
                    eventType = AuditEventType.CLOUD_SYNC.value,
                    destination = config.supabaseUrl,
                    dataSummary = "${batch.size} ${table.name} sent to your account",
                    textLengthSent = body.length
                )
            )
        }
    }

    private suspend fun <R : SyncRecord> request(
        table: TableSync<*, R>,
        method: String,
        query: List<Pair<String, String>>,
        body: String? = null,
        headers: Map<String, String> = emptyMap()
    ): List<R> {
        val response = auth.authorized { token ->
            client.send(method, "rest/v1/${table.name}", token, body, query, headers)
        }
        val records = when (response) {
            is ApiResult.Failure -> response
            is ApiResult.Success -> SupabaseClient.decode(response.value) { text ->
                // Reading the stamp here turns a row without one into a clear failure.
                decodeFromString(ListSerializer(table.serializer), text).onEach { it.serverUpdatedAt }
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

        /** Returns whether anything changed locally. */
        abstract suspend fun merge(remote: R): Boolean
        abstract suspend fun settle(sent: L, saved: R)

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
    }

    private inner class EntitySync : TableSync<EntityProfile, EntityRecord>("entities", EntityRecord.serializer()) {
        override fun id(row: EntityProfile) = row.id
        override fun record(row: EntityProfile) = EntityRecord.from(row)
        override suspend fun dirty(limit: Int) = entities.getDirty(limit)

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
    }

    companion object {
        const val PAGE_SIZE = 500
        const val PUSH_BATCH_SIZE = 100
        private const val NEVER = 0L
        const val CURSOR_OVERLAP_MS = 5_000L
    }
}
