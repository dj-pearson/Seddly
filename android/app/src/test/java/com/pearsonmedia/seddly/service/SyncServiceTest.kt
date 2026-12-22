package com.pearsonmedia.seddly.service

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.pearsonmedia.seddly.data.local.entity.EntityProfile
import com.pearsonmedia.seddly.data.remote.ServiceFailure
import com.pearsonmedia.seddly.data.remote.WireDate
import com.pearsonmedia.seddly.domain.SubscriptionTier
import com.pearsonmedia.seddly.service.sync.SyncResult
import com.pearsonmedia.seddly.service.sync.SyncService
import com.pearsonmedia.seddly.support.FakeBackend
import com.pearsonmedia.seddly.support.TestStorage
import com.pearsonmedia.seddly.support.commitment
import com.pearsonmedia.seddly.support.day
import com.pearsonmedia.seddly.support.runTimed
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.mockwebserver.RecordedRequest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.time.Instant

@RunWith(AndroidJUnit4::class)
class SyncServiceTest {
    @get:Rule
    val backend = FakeBackend()

    @get:Rule
    val storage = TestStorage(SubscriptionTier.PRO_PLUS)

    private val dao get() = storage.database.commitmentDao()
    private val entities get() = storage.database.entityDao()
    private val sync by lazy {
        SyncService(storage.database, backend.client, backend.auth, storage.tier, backend.config, storage.settings, storage.reminders)
    }

    private fun stamp(secondsFromNow: Long): String =
        Instant.ofEpochMilli(System.currentTimeMillis() + secondsFromNow * 1000).toString()

    private fun row(id: String, summary: String, updatedAt: String, deletedAt: String? = null, deadline: String? = null) =
        """{"id":"$id","user_id":"u","entity_name":"Acme","summary":"$summary","full_text":null,"deadline":${deadline.json()},
        "dollar_amount":12.5,"status":"pending","confidence":8,"ai_reasoning":null,"source":"auto","category":"housing",
        "screenshot_date":null,"notes":null,"calendar_event_id":null,"custom_status_label":null,"workflow_id":null,
        "created_at":"2026-01-01T00:00:00+00:00","deleted_at":${deletedAt.json()},"updated_at":"$updatedAt"}"""

    private fun String?.json() = if (this == null) "null" else "\"$this\""

    /** Returns what was pushed with a server stamp, as PostgREST does. */
    private fun echo(request: RecordedRequest, updatedAt: String = stamp(0)) = FakeBackend.json(
        Json.parseToJsonElement(request.body.clone().readUtf8()).jsonArray
            .map { JsonObject(it.jsonObject + ("updated_at" to JsonPrimitive(updatedAt))) }.toString()
    )

    private fun pushed(table: String) = backend.sent("POST /rest/v1/$table")
        .flatMap { Json.parseToJsonElement(it.body.clone().readUtf8()).jsonArray }.map { it.jsonObject }

    @Before
    fun setUp() {
        backend.signIn()
        backend.reply("GET /rest/v1/commitments", "[]")
        backend.reply("GET /rest/v1/entities", "[]")
        backend.on("POST /rest/v1/commitments") { echo(it) }
        backend.on("POST /rest/v1/entities") { echo(it) }
    }

    @Test
    fun `only a signed-in Pro+ user syncs`() = runTimed {
        storage.tier.currentTier.value = SubscriptionTier.PRO
        assertEquals(SyncResult.NotEligible, sync.sync())
        storage.tier.currentTier.value = SubscriptionTier.PRO_PLUS
        backend.auth.signOut()
        assertEquals(SyncResult.NotEligible, sync.sync())
        assertTrue(backend.requests.isEmpty())
    }

    @Test
    fun `a new remote row is inserted, counted and gets reminders`() = runTimed {
        backend.reply("GET /rest/v1/commitments", "[${row("r1", "Paint the fence", stamp(-60), deadline = WireDate.format(day(4)))}]")
        assertEquals(SyncResult.Success(merged = 1, pushed = 0), sync.sync())
        val saved = checkNotNull(dao.getById("r1"))
        assertEquals("Paint the fence", saved.summary)
        assertFalse(saved.needsSync)
        assertEquals(day(4), storage.reminders.scheduled["r1"]?.deadline)
        assertNotNull(storage.settings.current().lastSyncAt)
        // Seen again inside the overlap: nothing changed, so nothing is counted.
        assertEquals(SyncResult.Success(merged = 0, pushed = 0), sync.sync())
    }

    @Test
    fun `the newer side wins a conflict`() = runTimed {
        val now = System.currentTimeMillis()
        dao.insert(commitment(id = "old", summary = "Local").copy(updatedAt = now - 100_000, lastSyncedAt = now - 200_000, calendarEventId = "7"))
        dao.insert(commitment(id = "new", summary = "Local").copy(updatedAt = now, lastSyncedAt = now - 200_000))
        backend.reply("GET /rest/v1/commitments", "[${row("old", "Remote", stamp(-50))},${row("new", "Remote", stamp(-50))}]")
        assertEquals(SyncResult.Success(merged = 1, pushed = 1), sync.sync())
        assertEquals("Remote", dao.getById("old")?.summary)
        assertEquals("Device-only fields stay", "7", dao.getById("old")?.calendarEventId)
        assertEquals("Local", dao.getById("new")?.summary)
        assertEquals(listOf("new"), pushed("commitments").map { it.getValue("id").jsonPrimitive.content })
    }

    @Test
    fun `deletions travel both ways and are final`() = runTimed {
        val now = System.currentTimeMillis()
        // Edited here later than it was deleted elsewhere: still deleted.
        dao.insert(commitment(id = "gone").copy(updatedAt = now, lastSyncedAt = now - 200_000))
        storage.repository.create(commitment(id = "mine"))
        storage.repository.delete("mine")
        backend.reply(
            "GET /rest/v1/commitments",
            "[${row("gone", "x", stamp(-50), deletedAt = stamp(-50))},${row("never", "x", stamp(-50), deletedAt = stamp(-50))}]"
        )
        assertEquals(SyncResult.Success(merged = 1, pushed = 2), sync.sync())
        assertNull(dao.getForSync("gone"))
        assertNull(dao.getForSync("never"))
        assertTrue("gone" in storage.reminders.cancelled)
        val tombstone = pushed("commitments").single()
        assertEquals("mine", tombstone.getValue("id").jsonPrimitive.content)
        assertNotNull(tombstone.getValue("deleted_at").jsonPrimitive.contentOrNull)
    }

    @Test
    fun `a tombstone returned by a push removes the row`() = runTimed {
        dao.insert(commitment(id = "a"))
        backend.reply("POST /rest/v1/commitments", "[${row("a", "x", stamp(0), deletedAt = stamp(0))}]")
        sync.sync()
        assertNull(dao.getForSync("a"))
    }

    @Test
    fun `push follows the contract`() = runTimed {
        dao.insert(commitment(id = "ABC"))
        dao.insert(commitment(id = "maybe").copy(needsReview = true))
        sync.sync()
        val request = backend.sent("POST /rest/v1/commitments").single()
        assertEquals("id", request.requestUrl?.queryParameter("on_conflict"))
        assertEquals("resolution=merge-duplicates,return=representation", request.getHeader("Prefer"))
        val body = pushed("commitments").single()
        assertFalse("user_id" in body)
        assertFalse("updated_at" in body)
        assertFalse("commitment_type" in body)
        assertTrue("Cleared fields are sent as null", "notes" in body && "deadline" in body)
    }

    @Test
    fun `an edit made while the push is in flight is pushed next`() = runTimed {
        dao.insert(commitment(id = "a", summary = "First").copy(updatedAt = 1_000))
        var edited = false
        backend.on("POST /rest/v1/commitments") {
            if (!edited) {
                edited = true
                runBlocking { storage.repository.update("a") { row -> row.copy(summary = "Second") } }
            }
            echo(it)
        }
        assertEquals(SyncResult.Success(merged = 0, pushed = 2), sync.sync())
        assertEquals(listOf("First", "Second"), pushed("commitments").map { it.getValue("summary").jsonPrimitive.content })
        assertEquals(false, dao.getById("a")?.needsSync)
    }

    @Test
    fun `pages continue after the last row and the overlap applies once`() = runTimed {
        val at = "2026-05-01T10:00:00.123456+00:00"
        val first = (0 until SyncService.PAGE_SIZE).joinToString(",", "[", "]") { row("id-%04d".format(it), "x", at) }
        backend.on("GET /rest/v1/commitments") {
            FakeBackend.json(if (it.requestUrl!!.queryParameter("or") == null) first else "[${row("last", "x", at)}]")
        }
        assertEquals(SyncResult.Success(merged = SyncService.PAGE_SIZE + 1, pushed = 0), sync.sync())
        val pages = backend.sent("GET /rest/v1/commitments").map { it.requestUrl!! }
        assertNull(pages[0].queryParameter("updated_at"))
        assertEquals("(updated_at.gt.\"$at\",and(updated_at.eq.\"$at\",id.gt.id-0499))", pages[1].queryParameter("or"))

        backend.reply("GET /rest/v1/commitments", "[]")
        sync.sync()
        val next = backend.sent("GET /rest/v1/commitments").last().requestUrl!!
        assertEquals("gt.2026-05-01T09:59:55.123Z", next.queryParameter("updated_at"))
    }

    @Test
    fun `failures are reported and keep unsent rows`() = runTimed {
        dao.insert(commitment(id = "a"))
        backend.reply("POST /rest/v1/commitments", """{"error":"subscription_required"}""", 403)
        assertEquals(ServiceFailure.SUBSCRIPTION_REQUIRED, (sync.sync() as SyncResult.Failed).reason)
        assertEquals(true, dao.getById("a")?.needsSync)
        assertNull(storage.settings.current().lastSyncAt)

        backend.reply("GET /rest/v1/commitments", """[{"id":"x"}]""")
        assertEquals(ServiceFailure.BAD_RESPONSE, (sync.sync() as SyncResult.Failed).reason)
    }

    @Test
    fun `a profile made on both devices becomes one`() = runTimed {
        storage.repository.create(commitment(entityName = "Acme"))
        backend.reply(
            "GET /rest/v1/entities",
            """[{"id":"e1","user_id":"u","name":"ACME","created_at":"2026-01-01T00:00:00+00:00","deleted_at":null,"updated_at":"${stamp(-5)}"}]"""
        )
        sync.sync()
        assertEquals(listOf("e1"), entities.getAll().map { it.id })
        assertTrue(pushed("entities").isEmpty())
    }

    @Test
    fun `another account never receives the first account's rows`() = runTimed {
        dao.insert(commitment(id = "clean"))
        entities.insert(EntityProfile(name = "Acme"))
        sync.sync()
        storage.repository.create(commitment(id = "unsent", entityName = "Zed"))

        backend.reply("POST /auth/v1/token", FakeBackend.session(userId = "second", isAnonymous = false))
        backend.auth.signInWithGoogle("t", "n")
        backend.requests.clear()
        sync.sync()
        assertNull(dao.getForSync("clean"))
        assertEquals(listOf("unsent"), pushed("commitments").map { it.getValue("id").jsonPrimitive.content })
    }

    @Test
    fun `an unsent edit of an old account's row continues as a new row`() = runTimed {
        dao.insert(commitment(id = "shared"))
        sync.sync()
        storage.repository.update("shared") { it.copy(summary = "Edited") }
        backend.reply("POST /auth/v1/token", FakeBackend.session(userId = "second", isAnonymous = false))
        backend.auth.signInWithGoogle("t", "n")
        backend.requests.clear()
        sync.sync()
        assertNull(dao.getForSync("shared"))
        val sent = pushed("commitments").single()
        assertEquals("Edited", sent.getValue("summary").jsonPrimitive.content)
        assertFalse(sent.getValue("id").jsonPrimitive.content == "shared")
    }
}
