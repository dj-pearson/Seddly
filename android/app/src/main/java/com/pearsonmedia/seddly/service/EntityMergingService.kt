package com.pearsonmedia.seddly.service

import androidx.room.withTransaction
import com.pearsonmedia.seddly.data.local.SeddlyDatabase
import com.pearsonmedia.seddly.data.repository.CommitmentRepository
import com.pearsonmedia.seddly.domain.EntityMatcher
import com.pearsonmedia.seddly.domain.PersonSummary
import javax.inject.Inject
import javax.inject.Singleton

/** Suggests and merges profiles that are probably the same person or company. */
@Singleton
class EntityMergingService @Inject constructor(
    private val database: SeddlyDatabase,
    private val repository: CommitmentRepository
) {
    private val entityDao = database.entityDao()

    /** Pairs worth asking about, the clearest first. Nothing merges without the user's say. */
    fun duplicates(people: List<PersonSummary>): List<Pair<PersonSummary, PersonSummary>> =
        people.flatMapIndexed { index, first -> people.drop(index + 1).map { first to it } }
            .map { it to EntityMatcher.similarity(it.first.name, it.second.name) }
            .filter { (_, similarity) -> similarity >= EntityMatcher.SUGGESTION_THRESHOLD }
            .sortedByDescending { (_, similarity) -> similarity }
            .map { (pair, _) -> pair }

    /** Moves the secondary's commitments to the primary and deletes the secondary. */
    suspend fun merge(primaryId: String, secondaryId: String): Boolean {
        if (primaryId == secondaryId) return false
        return database.withTransaction {
            val primary = entityDao.getById(primaryId) ?: return@withTransaction false
            val secondary = entityDao.getById(secondaryId) ?: return@withTransaction false
            val key = EntityMatcher.key(secondary.name)
            // Compared here rather than in SQL, whose LOWER only knows ASCII.
            database.commitmentDao().getAllLive()
                .filter { EntityMatcher.key(it.entityName) == key }
                .forEach { row -> repository.update(row.id) { it.copy(entityName = primary.name) } }
            entityDao.softDelete(secondaryId)
            true
        }
    }
}
