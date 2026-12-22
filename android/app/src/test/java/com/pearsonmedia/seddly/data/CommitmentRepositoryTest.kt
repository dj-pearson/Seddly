package com.pearsonmedia.seddly.data

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.pearsonmedia.seddly.data.local.entity.CommitmentStatus
import com.pearsonmedia.seddly.data.local.entity.EntityProfile
import com.pearsonmedia.seddly.data.local.entity.SyncCursor
import com.pearsonmedia.seddly.data.repository.SaveResult
import com.pearsonmedia.seddly.domain.PersonSummary
import com.pearsonmedia.seddly.domain.SubscriptionTier
import com.pearsonmedia.seddly.service.EntityMergingService
import com.pearsonmedia.seddly.support.TestStorage
import com.pearsonmedia.seddly.support.commitment
import com.pearsonmedia.seddly.support.day
import com.pearsonmedia.seddly.support.runTimed
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class CommitmentRepositoryTest {
    @get:Rule
    val storage = TestStorage()
    private val repository get() = storage.repository
    private val dao get() = storage.database.commitmentDao()

    @Test
    fun `free plan stops at five active commitments and saves none of a batch that does not fit`() = runTimed {
        repeat(4) { assertTrue(repository.create(commitment()) is SaveResult.Saved) }
        assertEquals(SaveResult.LimitReached(5), repository.create(listOf(commitment(), commitment())))
        assertEquals(4, dao.countActive())

        repository.create(commitment(id = "fifth"))
        assertTrue(repository.create(commitment()) is SaveResult.LimitReached)
        repository.updateStatus("fifth", CommitmentStatus.FULFILLED)
        assertTrue(repository.create(commitment()) is SaveResult.Saved)

        storage.tier.currentTier.value = SubscriptionTier.PRO
        assertTrue(repository.create(commitment()) is SaveResult.Saved)
    }

    @Test
    fun `every change reconciles reminders`() = runTimed {
        repository.create(commitment(id = "a", deadline = day(3)))
        assertEquals(day(3), storage.reminders.scheduled["a"]?.deadline)

        repository.update("a") { it.copy(deadline = day(9)) }
        assertEquals(day(9), storage.reminders.scheduled["a"]?.deadline)

        repository.updateStatus("a", CommitmentStatus.DISPUTED)
        assertEquals("disputed", storage.reminders.scheduled["a"]?.status)

        repository.delete("a")
        assertNull(storage.reminders.scheduled["a"])
        assertTrue(repository.restore("a"))
        assertNotNull(storage.reminders.scheduled["a"])
    }

    @Test
    fun `a past deadline is overdue at once and moving it clears that`() = runTimed {
        repository.create(commitment(id = "a", deadline = day(-1)))
        assertEquals("overdue", repository.getById("a")?.status)
        repository.update("a") { it.copy(deadline = day(1)) }
        assertEquals("pending", repository.getById("a")?.status)
    }

    @Test
    fun `refreshing overdue status is not an edit`() = runTimed {
        dao.insert(commitment(id = "a", deadline = day(-1)).copy(needsSync = false, updatedAt = 5))
        dao.insert(commitment(id = "b", deadline = day(0)))
        assertEquals(1, repository.refreshOverdue())
        val row = checkNotNull(repository.getById("a"))
        assertEquals("overdue", row.status)
        assertEquals(5, row.updatedAt)
        assertFalse(row.needsSync)
        assertEquals("pending", repository.getById("b")?.status)
    }

    @Test
    fun `fulfilment time is kept and cleared`() = runTimed {
        repository.create(commitment(id = "a"))
        repository.updateStatus("a", CommitmentStatus.FULFILLED)
        val at = checkNotNull(repository.getById("a")?.fulfilledAt)
        repository.update("a") { it.copy(notes = "Paid in cash") }
        assertEquals(at, repository.getById("a")?.fulfilledAt)
        repository.updateStatus("a", CommitmentStatus.PENDING)
        assertNull(repository.getById("a")?.fulfilledAt)
    }

    @Test
    fun `names that differ only in case, accents or spaces share one profile`() = runTimed {
        repository.create(commitment(entityName = "José  Ruiz"))
        repository.create(commitment(id = "b", entityName = " jose ruiz"))
        assertEquals("José  Ruiz", repository.getById("b")?.entityName)
        assertEquals(1, storage.database.entityDao().getAll().size)
        assertEquals(2, PersonSummary.of(storage.database.entityDao().getAll(), repository.getAll()).single().total)
    }

    @Test
    fun `review items stay out of the ledger and its limit until kept`() = runTimed {
        repeat(5) { repository.create(commitment()) }
        repository.create(commitment(id = "maybe").copy(needsReview = true))
        assertEquals(5, repository.observeAll().first().size)
        assertEquals(listOf("maybe"), repository.observeNeedingReview().first().map { it.id })
        assertTrue(repository.keepReviewed("maybe") is SaveResult.LimitReached)
        storage.tier.currentTier.value = SubscriptionTier.PRO
        assertTrue(repository.keepReviewed("maybe") is SaveResult.Saved)
        assertEquals(6, repository.observeAll().first().size)
    }

    @Test
    fun `a synced deletion cannot be undone and old tombstones go`() = runTimed {
        repository.create(commitment(id = "a"))
        repository.delete("a")
        val deleted = checkNotNull(dao.getForSync("a"))
        dao.markPushed("a", deleted.updatedAt, deleted.updatedAt)
        assertFalse(repository.restore("a"))

        repository.create(commitment(id = "local"))
        repository.delete("local")
        repository.purgeTombstones(System.currentTimeMillis() + TimeUnit.DAYS.toMillis(2))
        assertNull(dao.getForSync("local"))
        assertNotNull(dao.getForSync("a"))
        repository.purgeTombstones(System.currentTimeMillis() + TimeUnit.DAYS.toMillis(31))
        assertNull(dao.getForSync("a"))
    }

    @Test
    fun `share links resolve by prefix only when unambiguous`() = runTimed {
        repository.create(commitment(id = "aaaaaaaa-1"))
        repository.create(commitment(id = "aaaaaaaa-2"))
        repository.create(commitment(id = "bbbbbbbb-1"))
        assertEquals("bbbbbbbb-1", repository.resolveId("BBBBBBBB"))
        assertNull(repository.resolveId("aaaaaaaa"))
        assertNull(repository.resolveId("cccccccc"))
    }

    @Test
    fun `merging moves commitments to the profile that stays`() = runTimed {
        val merging = EntityMergingService(storage.database, repository)
        repository.create(commitment(id = "a", entityName = "Acme Plumbing"))
        repository.create(commitment(id = "b", entityName = "Acme Plumbing Inc"))
        repository.create(commitment(id = "c", entityName = "Zed Rentals"))
        val people = PersonSummary.of(storage.database.entityDao().getAll(), repository.getAll())
        val (first, second) = merging.duplicates(people).single()
        assertTrue(merging.merge(first.id, second.id))
        assertEquals("Acme Plumbing", repository.getById("b")?.entityName)
        assertEquals(listOf("Acme Plumbing", "Zed Rentals"), storage.database.entityDao().getAll().map(EntityProfile::name))
        assertFalse(merging.merge(first.id, second.id))
    }

    @Test
    fun `a deletion waits for the server while this phone syncs`() = runTimed {
        storage.database.syncCursorDao().put(SyncCursor("commitments", "user", 0))
        repository.create(commitment(id = "sent"))
        // The server may have stored it even if its answer never arrived.
        repository.delete("sent")
        repository.purgeTombstones(System.currentTimeMillis() + TimeUnit.DAYS.toMillis(2))
        assertNotNull(dao.getForSync("sent"))
    }

    @Test
    fun `leaving the screen does not cut a save in half`() = runTimed {
        coroutineScope {
            val job = launch(Dispatchers.Unconfined) { repository.create(commitment(id = "a", deadline = day(3))) }
            job.cancelAndJoin()
        }
        assertNotNull(dao.getById("a"))
        assertNotNull(storage.reminders.scheduled["a"])
    }
}
