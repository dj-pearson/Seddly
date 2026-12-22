package com.pearsonmedia.seddly.service

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.pearsonmedia.seddly.data.local.entity.CommitmentEntity
import com.pearsonmedia.seddly.data.local.entity.CommitmentType
import com.pearsonmedia.seddly.data.remote.ApiResult
import com.pearsonmedia.seddly.data.remote.ServiceFailure
import com.pearsonmedia.seddly.data.remote.WireDate
import com.pearsonmedia.seddly.domain.DeadlineRules
import com.pearsonmedia.seddly.domain.SubscriptionTier
import com.pearsonmedia.seddly.service.ai.AIExtractionService
import com.pearsonmedia.seddly.service.capture.CommitmentDraft
import com.pearsonmedia.seddly.service.sync.CommitmentRecord
import com.pearsonmedia.seddly.service.sync.EntityRecord
import com.pearsonmedia.seddly.support.FakeBackend
import com.pearsonmedia.seddly.support.TestStorage
import com.pearsonmedia.seddly.support.commitment
import com.pearsonmedia.seddly.support.fixture
import com.pearsonmedia.seddly.support.runTimed
import kotlinx.coroutines.flow.first
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.time.LocalDate
import java.time.ZoneId

/** Runs the real clients against supabase/functions/_shared/fixtures, the files the server's own tests use. */
@RunWith(AndroidJUnit4::class)
class ContractTest {
    @get:Rule
    val backend = FakeBackend()

    @get:Rule
    val storage = TestStorage(SubscriptionTier.PRO_PLUS)

    private val ai by lazy {
        AIExtractionService(backend.client, backend.auth, storage.tier, backend.config, storage.database.privacyAuditDao())
    }

    private fun parsed(name: String) = Json.parseToJsonElement(fixture(name))

    @Test
    fun `extraction request and response`() = runTimed {
        backend.signIn()
        val contract = parsed("extract-commitments.json").jsonObject
        backend.reply("POST /functions/v1/extract-commitments", contract["response"].toString())
        val text = contract.getValue("request").jsonObject.getValue("text").jsonPrimitive.content

        val found = (ai.extractCommitments(text) as ApiResult.Success).value
        val request = backend.sent("POST /functions/v1/extract-commitments").single()
        assertEquals(contract["request"], Json.parseToJsonElement(request.body.readUtf8()))
        assertEquals("Bearer access-1", request.getHeader("Authorization"))

        assertEquals(2, found.size)
        val zone = ZoneId.of("Pacific/Kiritimati")
        val draft = CommitmentDraft.fromAI(found[0], text, zone)
        assertEquals("Landlord", draft.entityName)
        assertEquals(LocalDate.of(2026, 12, 25), DeadlineRules.toLocalDate(checkNotNull(draft.deadline), zone))
        assertEquals(9, draft.confidence)
        assertEquals(CommitmentType.FIRM_PROMISE, draft.type)
        assertEquals(false, draft.needsReview)
        assertEquals(1200.5, found[1].amount)
        assertTrue("Confidence 5 needs a person", found[1].needsReview)

        val audit = storage.database.privacyAuditDao().observeAll().first().single()
        assertEquals("ai_extraction", audit.eventType)
        assertEquals(backend.config.supabaseUrl, audit.destination)

        backend.reply("POST /functions/v1/extract-commitments", contract["empty_response"].toString())
        assertEquals(ApiResult.Success(emptyList<Any>()), ai.extractCommitments(text))
    }

    @Test
    fun `a malformed answer is a failure, not an empty result`() = runTimed {
        backend.signIn()
        backend.reply("POST /functions/v1/extract-commitments", """{"items":[]}""")
        assertEquals(ApiResult.Failure(ServiceFailure.BAD_RESPONSE), ai.extractCommitments("I will pay"))
    }

    @Test
    fun `the free plan sends nothing`() = runTimed {
        backend.signIn()
        storage.tier.currentTier.value = SubscriptionTier.FREE
        assertEquals(ApiResult.Failure(ServiceFailure.SUBSCRIPTION_REQUIRED), ai.extractCommitments("I will pay"))
        assertEquals(ApiResult.Failure(ServiceFailure.SUBSCRIPTION_REQUIRED), ai.disputeSummary("Acme", listOf(commitment())))
        assertTrue(backend.requests.isEmpty())
    }

    @Test
    fun `dispute request and response`() = runTimed {
        backend.signIn()
        val contract = parsed("generate-dispute-summary.json").jsonObject
        backend.reply("POST /functions/v1/generate-dispute-summary", contract["response"].toString())
        val rows = listOf(
            commitment(summary = "Fix the heater", status = "overdue", deadline = WireDate.parse("2026-11-20T00:00:00Z"))
                .copy(screenshotDate = WireDate.parse("2026-11-13T09:30:00Z"), source = "share_sheet"),
            commitment(summary = "Return the deposit", status = "fulfilled")
                .copy(dollarAmount = 1200.0, screenshotDate = WireDate.parse("2026-10-02T18:00:00Z"), source = "auto")
        )
        val result = ai.disputeSummary("Acme Property Management", rows)
        assertEquals(contract.getValue("response").jsonObject.getValue("summary").jsonPrimitive.content, (result as ApiResult.Success).value)

        val sent = Json.parseToJsonElement(backend.sent("POST /functions/v1/generate-dispute-summary").single().body.readUtf8())
        // 1200 and 1200.0 are the same JSON number.
        assertEquals(contract["request"].toString(), sent.toString().replace("1200.0", "1200"))
        assertEquals(ApiResult.Failure(ServiceFailure.INVALID_REQUEST), ai.disputeSummary("Acme", List(101) { commitment() }))
    }

    @Test
    fun `every error in the contract maps to a message for the user`() = runTimed {
        val expected = mapOf(
            401 to ServiceFailure.SIGNED_OUT, 403 to ServiceFailure.SUBSCRIPTION_REQUIRED, 400 to ServiceFailure.INVALID_REQUEST,
            404 to ServiceFailure.INVALID_REQUEST, 405 to ServiceFailure.INVALID_REQUEST, 429 to ServiceFailure.RATE_LIMITED,
            502 to ServiceFailure.SERVICE_UNAVAILABLE, 500 to ServiceFailure.SERVICE_UNAVAILABLE
        )
        val errors = parsed("errors.json").jsonArray.map { it.jsonObject }
        assertEquals(expected.keys, errors.map { it.getValue("status").jsonPrimitive.int }.toSet())
        errors.forEach { error ->
            val status = error.getValue("status").jsonPrimitive.int
            val retryAfter = error["headers"]?.jsonObject?.get("Retry-After")?.jsonPrimitive?.content
            backend.on("GET /x") {
                FakeBackend.json(error["body"].toString(), status).apply { retryAfter?.let { setHeader("Retry-After", it) } }
            }
            assertEquals(ApiResult.Failure(expected.getValue(status), retryAfter?.toLong(), status = status), backend.client.send("GET", "x", "token"))
        }
    }

    @Test
    fun `sync rows survive a round trip and only omit device-only columns`() {
        val rows = parsed("sync-commitments.json").jsonObject
        val responses = rows.getValue("response").jsonArray.map { Json { ignoreUnknownKeys = true }.decodeFromJsonElement(CommitmentRecord.serializer(), it) }
        rows.getValue("push_request").jsonArray.map { it.jsonObject }.zip(responses).forEach { (request, response) ->
            val entity: CommitmentEntity = response.toEntity()
            assertEquals(WireDate.parse("2026-12-22T10:00:01.123Z"), entity.lastSyncedAt)
            // The server stamps a deletion with its own time, so that one is not the one that was sent.
            assertEquals(request.getValue("deleted_at") is JsonNull, response.deletedAt == null)
            val local = entity.copy(deletedAt = request.getValue("deleted_at").jsonPrimitive.contentOrNull?.let(WireDate::parse))
            val sent = Json { encodeDefaults = true }.encodeToJsonElement(CommitmentRecord.serializer(), CommitmentRecord.from(local)).jsonObject
            // Left out so a push never clears what iOS stored there.
            assertEquals(setOf("calendar_event_id", "workflow_id"), request.keys - sent.keys)
            assertEquals(JsonObject(request - setOf("calendar_event_id", "workflow_id")), JsonObject(sent - "updated_at"))
        }

        val entities = parsed("sync-entities.json").jsonObject
        val entity = Json { ignoreUnknownKeys = true }
            .decodeFromJsonElement(EntityRecord.serializer(), entities.getValue("response").jsonArray.single()).toEntity()
        val sent = Json { encodeDefaults = true }.encodeToJsonElement(EntityRecord.serializer(), EntityRecord.from(entity)).jsonObject
        assertEquals(entities.getValue("push_request").jsonArray.single(), JsonObject(sent - "updated_at"))
        assertNull(entity.deletedAt)
    }
}
