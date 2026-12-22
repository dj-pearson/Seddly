package com.pearsonmedia.seddly.service.ai

import com.pearsonmedia.seddly.data.local.dao.PrivacyAuditDao
import com.pearsonmedia.seddly.data.local.entity.AuditEventType
import com.pearsonmedia.seddly.data.local.entity.CommitmentCategory
import com.pearsonmedia.seddly.data.local.entity.CommitmentEntity
import com.pearsonmedia.seddly.data.local.entity.CommitmentType
import com.pearsonmedia.seddly.data.local.entity.PrivacyAuditEntry
import com.pearsonmedia.seddly.data.remote.ApiResult
import com.pearsonmedia.seddly.data.remote.BackendConfig
import com.pearsonmedia.seddly.data.remote.ServiceFailure
import com.pearsonmedia.seddly.data.remote.SupabaseClient
import com.pearsonmedia.seddly.data.remote.WireDate
import com.pearsonmedia.seddly.data.remote.map
import com.pearsonmedia.seddly.domain.MoneyParser
import com.pearsonmedia.seddly.domain.SubscriptionTier
import com.pearsonmedia.seddly.domain.TierProvider
import com.pearsonmedia.seddly.service.auth.AuthService
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.addJsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray
import java.time.LocalDate
import javax.inject.Inject
import javax.inject.Singleton

/**
 * One item of the extract-commitments response. `text` and `confidence` have no
 * default: a contract change must fail loudly instead of saving blank rows.
 */
@Serializable
data class ExtractedCommitment(
    val text: String,
    @SerialName("made_by") val madeBy: String?,
    val type: String? = null,
    val category: String? = null,
    val deadline: String? = null,
    @SerialName("dollar_amount") val dollarAmount: Double? = null,
    val confidence: Int,
    val reasoning: String? = null
) {
    val commitmentType: CommitmentType? get() = type?.let(CommitmentType::fromValue)
    val commitmentCategory: CommitmentCategory get() = CommitmentCategory.fromValue(category.orEmpty())
    val clampedConfidence: Int get() = confidence.coerceIn(0, 10)
    val deadlineDay: LocalDate? get() = WireDate.parseDay(deadline)
    val amount: Double?
        get() = dollarAmount?.takeIf { it > 0 && it <= MoneyParser.MAXIMUM.toDouble() }

    /** The model's placeholder names are treated as "no name". */
    val counterparty: String?
        get() = madeBy?.trim()?.takeIf { it.isNotEmpty() && it.lowercase() !in PLACEHOLDER_NAMES }

    /** Below 4 is noise; 4 to 6 needs a person to confirm it. Same bands as iOS. */
    val isUsable: Boolean
        get() = clampedConfidence >= MIN_CONFIDENCE && commitmentType != CommitmentType.IRRELEVANT && text.isNotBlank()
    val needsReview: Boolean get() = clampedConfidence < CONFIDENT || counterparty == null

    companion object {
        const val MIN_CONFIDENCE = 4
        const val CONFIDENT = 7
        private val PLACEHOLDER_NAMES = setOf("unknown", "user", "n/a", "none", "null")
    }
}

@Serializable
internal data class ExtractionResponse(val commitments: List<ExtractedCommitment>)

@Serializable
private data class DisputeSummaryResponse(val summary: String)

/**
 * The two AI calls. Callers must have shown the text to the user, or hold the
 * user's explicit opt-in to automatic analysis, before calling.
 */
@Singleton
class AIExtractionService @Inject constructor(
    private val client: SupabaseClient,
    private val auth: AuthService,
    private val tier: TierProvider,
    private val config: BackendConfig,
    private val privacyAuditDao: PrivacyAuditDao
) {
    val isConfigured: Boolean get() = config.isConfigured

    /** An empty list means the model found nothing; a problem is always a Failure. */
    suspend fun extractCommitments(text: String): ApiResult<List<ExtractedCommitment>> {
        if (!tier.load().isAIExtractionEnabled) return ApiResult.Failure(ServiceFailure.SUBSCRIPTION_REQUIRED)
        val sent = text.trim()
        if (sent.isEmpty() || sent.length > MAX_TEXT_LENGTH) return ApiResult.Failure(ServiceFailure.INVALID_REQUEST)
        return call<ExtractionResponse>("extract-commitments", buildJsonObject { put("text", sent) }, AuditEventType.AI_EXTRACTION, "Screenshot text sent to find commitments", EXTRACT_TIMEOUT_SECONDS)
            .map { response -> response.commitments.filter { it.isUsable } }
    }

    /** Pro+. [commitments] must be what the user saw and chose to send. */
    suspend fun disputeSummary(entityName: String, commitments: List<CommitmentEntity>): ApiResult<String> {
        if (tier.load() != SubscriptionTier.PRO_PLUS) return ApiResult.Failure(ServiceFailure.SUBSCRIPTION_REQUIRED)
        if (commitments.isEmpty() || commitments.size > MAX_DISPUTE_ITEMS) return ApiResult.Failure(ServiceFailure.INVALID_REQUEST)
        val body = buildJsonObject {
            put("entity_name", entityName)
            putJsonArray("commitments") {
                commitments.forEach { c ->
                    addJsonObject {
                        put("summary", c.summary)
                        put("deadline", c.deadline?.let(WireDate::format))
                        put("dollar_amount", c.dollarAmount)
                        put("status", c.status)
                        put("screenshot_date", WireDate.format(c.screenshotDate ?: c.createdAt))
                        put("source", c.source)
                    }
                }
            }
        }
        return call<DisputeSummaryResponse>(
            "generate-dispute-summary", body, AuditEventType.DISPUTE_SUMMARY,
            "${commitments.size} commitments sent for a dispute summary", DISPUTE_TIMEOUT_SECONDS
        ).map { it.summary }
    }

    private suspend inline fun <reified T> call(
        function: String,
        payload: JsonObject,
        event: AuditEventType,
        auditNote: String,
        timeoutSeconds: Long
    ): ApiResult<T> {
        val body = payload.toString()
        val response = auth.authorized { token ->
            // Logged when the text leaves the device, whatever the server then answers.
            privacyAuditDao.insert(
                PrivacyAuditEntry(
                    eventType = event.value,
                    destination = config.supabaseUrl,
                    dataSummary = auditNote,
                    textLengthSent = body.length
                )
            )
            client.send("POST", "functions/v1/$function", token, body, timeoutSeconds = timeoutSeconds)
        }
        return when (response) {
            is ApiResult.Failure -> response
            is ApiResult.Success -> SupabaseClient.decode(response.value) { decodeFromString<T>(it) }
        }
    }

    companion object {
        /** Limit enforced by the function. */
        const val MAX_TEXT_LENGTH = 10_000
        const val MAX_DISPUTE_ITEMS = 100

        // The contract asks for at least 60 and 130 seconds.
        private const val EXTRACT_TIMEOUT_SECONDS = 75L
        private const val DISPUTE_TIMEOUT_SECONDS = 140L
    }
}
