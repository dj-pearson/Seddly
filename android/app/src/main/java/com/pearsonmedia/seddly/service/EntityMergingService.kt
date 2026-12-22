package com.pearsonmedia.seddly.service

import androidx.room.withTransaction
import com.pearsonmedia.seddly.data.local.SeddlyDatabase
import com.pearsonmedia.seddly.data.local.entity.EntityProfile
import com.pearsonmedia.seddly.data.repository.CommitmentRepository
import com.pearsonmedia.seddly.domain.EntityMatcher
import javax.inject.Inject
import javax.inject.Singleton

/** Suggests and merges profiles that are probably the same person or company. */
@Singleton
class EntityMergingService @Inject constructor(
    private val database: SeddlyDatabase,
    private val repository: CommitmentRepository
) {
    private val entityDao = database.entityDao()

    /** Pairs worth asking about. Nothing merges without the user's say. */
    suspend fun findDuplicates(): List<Pair<EntityProfile, EntityProfile>> {
        val entities = entityDao.getAll()
        return entities.flatMapIndexed { index, first ->
            entities.drop(index + 1)
                .filter { EntityMatcher.similarity(first.name, it.name) >= EntityMatcher.SUGGESTION_THRESHOLD }
                .map { first to it }
        }
    }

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
