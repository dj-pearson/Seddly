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
import com.pearsonmedia.seddly.support.fixture
import com.pearsonmedia.seddly.support.runTimed
import java.time.Instant
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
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
        backend.reply("GET /rest/v1/purged_ids", "[]")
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
        dao.insert(commitment(id = "old", summary = "Local").copy(updatedAt = now - 100_000, lastSyncedAt = now - 200_000, snoozedUntil = 7))
        dao.insert(commitment(id = "new", summary = "Local").copy(updatedAt = now, lastSyncedAt = now - 200_000))
        backend.reply("GET /rest/v1/commitments", "[${row("old", "Remote", stamp(-50))},${row("new", "Remote", stamp(-50))}]")
        assertEquals(SyncResult.Success(merged = 1, pushed = 1), sync.sync())
        assertEquals("Remote", dao.getById("old")?.summary)
        assertEquals("Device-only fields stay", 7L, dao.getById("old")?.snoozedUntil)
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
        backend.on("PATCH /rest/v1/commitments") { FakeBackend.json("[${row("mine", "x", stamp(0), deletedAt = stamp(0))}]") }
        assertEquals(SyncResult.Success(merged = 1, pushed = 2), sync.sync())
        assertNull(dao.getForSync("gone"))
        assertNull(dao.getForSync("never"))
        assertTrue("gone" in storage.reminders.cancelled)
        assertTrue("Never as an upsert", pushed("commitments").isEmpty())
        val request = backend.sent("PATCH /rest/v1/commitments").single()
        assertEquals("in.(mine)", request.requestUrl?.queryParameter("id"))
        val body = Json.parseToJsonElement(request.body.readUtf8()).jsonObject
        assertEquals(setOf("deleted_at"), body.keys)
        assertNotNull(WireDate.parse(body.getValue("deleted_at").jsonPrimitive.content))
        assertEquals("Sent once", false, dao.getForSync("mine")?.needsSync)
    }

    @Test
    fun `after a subscription lapses only deletions are sent`() = runTimed {
        dao.insert(commitment(id = "a"))
        dao.insert(commitment(id = "b"))
        sync.sync()
        storage.tier.currentTier.value = SubscriptionTier.FREE
        backend.requests.clear()
        storage.repository.update("a") { it.copy(summary = "Edited") }
        assertEquals(SyncResult.NotEligible, sync.sync())
        assertTrue("Nothing to delete, so no request", backend.requests.isEmpty())

        storage.repository.delete("b")
        backend.reply("PATCH /rest/v1/commitments", """{"error":"service_unavailable"}""", 503)
        assertTrue(sync.sync() is SyncResult.Failed)
        assertEquals(true, dao.getForSync("b")?.needsSync)

        // A row the server no longer has is as good as deleted.
        backend.reply("PATCH /rest/v1/commitments", "[]")
        assertEquals(SyncResult.Success(merged = 0, pushed = 1), sync.sync())
        assertNull(dao.getForSync("b"))
        assertEquals(true, dao.getForSync("a")?.needsSync)
        assertEquals(setOf("PATCH"), backend.requests.map { it.method }.toSet())
    }

    @Test
    fun `purged rows are deleted after the pull, from the cursor before it`() = runTimed {
        val sent = Json.parseToJsonElement(fixture("sync-purged-ids.json")).jsonObject
        val gone = "0c9d7e52-88a1-4f0e-b1a7-5d2e9f7a6b13"
        backend.reply("GET /rest/v1/commitments", "[${row("r1", "x", "2026-05-01T10:00:00Z")}]")
        backend.reply("GET /rest/v1/entities", """[{"id":"e1","user_id":"u","name":"Acme","created_at":"2026-01-01T00:00:00Z","deleted_at":null,"updated_at":"2026-05-02T10:00:00Z"}]""")
        sync.sync()
        assertNull(backend.sent("GET /rest/v1/purged_ids").single().requestUrl!!.queryParameter("deleted_at"))

        // The rows have moved on, but this part failed and must cover the same time again.
        dao.insert(commitment(id = gone).copy(needsSync = true, lastSyncedAt = 1))
        storage.reminders.scheduled[gone] = commitment(id = gone)
        backend.reply("GET /rest/v1/commitments", "[${row("r1", "y", "2026-06-01T10:00:00Z")}]")
        backend.reply("GET /rest/v1/entities", """[{"id":"e1","user_id":"u","name":"Acme","created_at":"2026-01-01T00:00:00Z","deleted_at":null,"updated_at":"2026-06-02T10:00:00Z"}]""")
        backend.reply("GET /rest/v1/purged_ids", "{}", 503)
        assertTrue(sync.sync() is SyncResult.Failed)
        assertNotNull(dao.getForSync(gone))
        backend.requests.clear()

        backend.reply("GET /rest/v1/purged_ids", sent.getValue("response").toString())
        assertEquals(SyncResult.Success(merged = 1, pushed = 0), sync.sync())
        assertNull(dao.getForSync(gone))
        assertTrue(gone in storage.reminders.cancelled)
        val gets = backend.requests.map { it.requestUrl!! }
        assertEquals(listOf("commitments", "entities", "purged_ids"), gets.map { it.pathSegments.last() })
        assertEquals("gt.2026-05-01T09:59:00Z", gets.last().queryParameter("deleted_at"))
        assertEquals("in.(commitments,entities)", gets.last().queryParameter("kind"))
    }

    @Test
    fun `a pushed row missing from the answer was purged`() = runTimed {
        dao.insert(commitment(id = "a"))
        dao.insert(commitment(id = "b"))
        backend.reply("POST /rest/v1/commitments", "[${row("a", "x", stamp(0))}]")
        sync.sync()
        assertEquals(false, dao.getForSync("a")?.needsSync)
        assertNull(dao.getForSync("b"))
    }

    @Test
    fun `an id that belongs to another account is replaced and sent again`() = runTimed {
        val taken = "7f1c2a9e-3b54-4d1a-9c55-0a6f3c1d2e4b"
        dao.insert(commitment(id = taken, summary = "Mine", deadline = day(3)))
        dao.insert(commitment(id = "other"))
        backend.on("POST /rest/v1/commitments") {
            if (taken in it.body.clone().readUtf8()) {
                FakeBackend.json(Json.parseToJsonElement(fixture("sync-id-taken.json")).jsonObject.getValue("body").toString(), 409)
            } else {
                echo(it)
            }
        }
        assertEquals(SyncResult.Success(merged = 0, pushed = 2), sync.sync())
        assertNull(dao.getForSync(taken))
        val renewed = dao.getAllLive().single { it.summary == "Mine" }
        assertEquals(false, renewed.needsSync)
        assertTrue("Reminders follow the new id", storage.reminders.scheduled.containsKey(renewed.id) && taken in storage.reminders.cancelled)

        backend.on("POST /rest/v1/commitments") { FakeBackend.json("""{"message":"id_taken","details":"unknown"}""", 409) }
        storage.repository.update("other") { it.copy(summary = "New") }
        assertTrue("An id that was not sent cannot loop", sync.sync() is SyncResult.Failed)
    }

    @Test
    fun `deletions of another account are not sent with this one`() = runTimed {
        dao.insert(commitment(id = "a"))
        sync.sync()
        storage.repository.delete("a")
        backend.reply("POST /auth/v1/token", FakeBackend.session(userId = "second", isAnonymous = false))
        backend.auth.signInWithGoogle("t", "n")
        storage.tier.currentTier.value = SubscriptionTier.PRO
        backend.requests.clear()
        assertEquals(SyncResult.NotEligible, sync.sync())
        assertTrue(backend.requests.isEmpty())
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
        assertEquals("gt.2026-05-01T09:59:00.123Z", next.queryParameter("updated_at"))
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

    private fun switchAccount(userId: String) = runBlocking {
        backend.reply("POST /auth/v1/token", FakeBackend.session(userId = userId, isAnonymous = false, access = "second"))
        backend.auth.signInWithGoogle("t", "n")
    }

    @Test
    fun `rows of one account never reach another that signs in during a sync`() = runTimed {
        dao.insert(commitment(id = "mine"))
        backend.on("GET /rest/v1/commitments") {
            switchAccount("second-user")
            FakeBackend.json("[${row("theirs", "x", stamp(-50))}]")
        }
        assertEquals(ServiceFailure.SIGNED_OUT, (sync.sync() as SyncResult.Failed).reason)
        assertNull("Read as the first account, so not stored for the second", dao.getForSync("theirs"))
        assertTrue("Sent as the second account", backend.requests.none { it.getHeader("Authorization") == "Bearer second" })
        assertEquals(true, dao.getForSync("mine")?.needsSync)
    }

    @Test
    fun `an answer that arrives after signing out is dropped`() = runTimed {
        backend.on("GET /rest/v1/commitments") {
            runBlocking { backend.auth.signOut() }
            FakeBackend.json("[${row("late", "x", stamp(-50))}]")
        }
        assertTrue(sync.sync() is SyncResult.Failed)
        assertNull(dao.getForSync("late"))
    }

    @Test
    fun `a sync that is cut off still sets the reminders of what it stored`() = runTimed {
        val reached = CompletableDeferred<Unit>()
        backend.reply("GET /rest/v1/commitments", "[${row("r1", "x", stamp(-60), deadline = WireDate.format(day(4)))}]")
        backend.on("GET /rest/v1/entities") {
            reached.complete(Unit)
            FakeBackend.json("[]").setHeadersDelay(2, TimeUnit.SECONDS)
        }
        coroutineScope {
            val job = launch(Dispatchers.Default) { sync.sync() }
            reached.await()
            job.cancelAndJoin()
        }
        assertNotNull(dao.getById("r1"))
        assertEquals(day(4), storage.reminders.scheduled["r1"]?.deadline)
    }

    @Test
    fun `a row with a broken date fails the sync instead of the app`() = runTimed {
        backend.reply("GET /rest/v1/commitments", "[${row("r1", "x", stamp(-60), deadline = "soon")}]")
        assertEquals(ServiceFailure.BAD_RESPONSE, (sync.sync() as SyncResult.Failed).reason)
        assertNull(dao.getForSync("r1"))
    }
}
