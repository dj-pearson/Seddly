package com.pearsonmedia.seddly.service.capture

import com.pearsonmedia.seddly.data.local.entity.CommitmentCategory
import com.pearsonmedia.seddly.data.local.entity.CommitmentEntity
import com.pearsonmedia.seddly.data.local.entity.CommitmentSource
import com.pearsonmedia.seddly.data.local.entity.CommitmentType
import com.pearsonmedia.seddly.domain.DeadlineRules
import com.pearsonmedia.seddly.domain.OnDeviceParser
import com.pearsonmedia.seddly.service.ai.ExtractedCommitment
import java.time.Instant
import java.time.ZoneId

/** A commitment read from text, before anyone has saved it. */
data class CommitmentDraft(
    /** Null when the text names nobody. The user is asked instead of a name being invented. */
    val entityName: String?,
    val summary: String,
    val fullText: String,
    val deadline: Long?,
    val dollarAmount: Double?,
    val category: CommitmentCategory,
    val type: CommitmentType?,
    val confidence: Int,
    val reasoning: String? = null,
    val needsReview: Boolean = false
) {
    fun toCommitment(
        source: CommitmentSource,
        imageUri: String?,
        capturedAt: Long,
        fallbackName: String
    ) = CommitmentEntity(
        entityName = entityName ?: fallbackName,
        summary = summary,
        fullText = fullText,
        deadline = deadline,
        dollarAmount = dollarAmount,
        category = category.value,
        commitmentType = (type ?: CommitmentType.FIRM_PROMISE).value,
        confidenceScore = confidence,
        aiReasoning = reasoning,
        source = source.value,
        screenshotUri = imageUri,
        screenshotDate = capturedAt,
        needsReview = needsReview
    )

    companion object {
        /** Everything the free tier reads, without a network call. Null when no text is left to use. */
        fun onDevice(text: String, capturedAt: Long, zone: ZoneId = ZoneId.systemDefault()): CommitmentDraft? {
            val parsed = OnDeviceParser.parse(text, Instant.ofEpochMilli(capturedAt).atZone(zone).toLocalDateTime())
                ?: return null
            return CommitmentDraft(
                entityName = parsed.counterparty,
                summary = parsed.summary,
                fullText = text,
                deadline = parsed.deadline?.let { DeadlineRules.toMillis(it, zone) },
                dollarAmount = parsed.dollarAmount,
                category = CommitmentCategory.UNCATEGORIZED,
                type = parsed.type,
                confidence = parsed.confidence
            )
        }

        fun fromAI(item: ExtractedCommitment, fullText: String, zone: ZoneId = ZoneId.systemDefault()) = CommitmentDraft(
            entityName = item.counterparty,
            summary = item.text.trim(),
            fullText = fullText,
            deadline = item.deadlineDay?.let { DeadlineRules.toMillis(it, zone) },
            dollarAmount = item.amount,
            category = item.commitmentCategory,
            type = item.commitmentType,
            confidence = item.clampedConfidence,
            reasoning = item.reasoning,
            needsReview = item.needsReview
        )
    }
}
