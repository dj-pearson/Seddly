package com.pearsonmedia.seddly.service.sync

import com.pearsonmedia.seddly.data.local.entity.CommitmentCategory
import com.pearsonmedia.seddly.data.local.entity.CommitmentEntity
import com.pearsonmedia.seddly.data.local.entity.CommitmentSource
import com.pearsonmedia.seddly.data.local.entity.CommitmentStatus
import com.pearsonmedia.seddly.data.local.entity.EntityProfile
import com.pearsonmedia.seddly.data.remote.WireDate
import com.pearsonmedia.seddly.domain.MoneyParser
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/** Anything the server puts its own time on. */
interface ServerStamped {
    val serverUpdatedAt: Long

    /** Throws IllegalArgumentException when a date cannot be read. */
    fun checkDates() {
        serverUpdatedAt
    }
}

/** One entry of `/rest/v1/purged_ids`. */
@Serializable
data class PurgedId(
    /** Name of the table the row was in. */
    val kind: String,
    val id: String,
    @SerialName("deleted_at") val deletedAt: String
) : ServerStamped {
    override val serverUpdatedAt: Long get() = WireDate.parse(deletedAt)
}

/** A server row. Every nullable column is always encoded, so clearing a field propagates. */
sealed interface SyncRecord : ServerStamped {
    val id: String
    val deletedAt: String?
    /** The server's own text, which carries more precision than milliseconds. */
    val updatedAt: String?
    override val serverUpdatedAt: Long
        get() = WireDate.parse(requireNotNull(updatedAt) { "Row $id has no updated_at" })
}

/**
 * `/rest/v1/commitments`. Fields the server lacks (`commitment_type`, a
 * snooze) and those that only mean something on one device (`calendar_event_id`,
 * the screenshot) are neither sent nor overwritten.
 */
@Serializable
data class CommitmentRecord(
    override val id: String,
    @SerialName("entity_name") val entityName: String,
    val summary: String,
    @SerialName("full_text") val fullText: String?,
    val deadline: String?,
    @SerialName("dollar_amount") val dollarAmount: Double?,
    val status: String,
    val confidence: Int,
    @SerialName("ai_reasoning") val aiReasoning: String?,
    val source: String,
    val category: String?,
    @SerialName("screenshot_date") val screenshotDate: String?,
    val notes: String?,
    @SerialName("custom_status_label") val customStatusLabel: String?,
    @SerialName("created_at") val createdAt: String,
    @SerialName("deleted_at") override val deletedAt: String?,
    @SerialName("updated_at") override val updatedAt: String? = null
) : SyncRecord {

    override fun checkDates() {
        super.checkDates()
        listOfNotNull(createdAt, deadline, screenshotDate).forEach(WireDate::parse)
    }

    fun toEntity(): CommitmentEntity = applyTo(
        CommitmentEntity(id = id, entityName = entityName, summary = summary, createdAt = WireDate.parse(createdAt))
    )

    /** Takes every synced field and keeps the ones that exist only on this device. */
    fun applyTo(local: CommitmentEntity): CommitmentEntity {
        val newStatus = CommitmentStatus.fromValue(status).value
        return local.copy(
            entityName = entityName,
            summary = summary,
            fullText = fullText.orEmpty(),
            deadline = deadline?.let(WireDate::parse),
            dollarAmount = dollarAmount,
            status = newStatus,
            confidenceScore = confidence.coerceIn(0, 10),
            aiReasoning = aiReasoning,
            source = CommitmentSource.fromValue(source).value,
            category = CommitmentCategory.fromValue(category.orEmpty()).value,
            screenshotDate = screenshotDate?.let(WireDate::parse),
            notes = notes,
            customStatusLabel = customStatusLabel,
            fulfilledAt = if (newStatus == CommitmentStatus.FULFILLED.value) local.fulfilledAt ?: serverUpdatedAt else null,
            updatedAt = serverUpdatedAt,
            lastSyncedAt = serverUpdatedAt,
            needsReview = false,
            needsSync = false
        )
    }

    companion object {
        /** Clamped to what the server's CHECK constraints accept. */
        fun from(row: CommitmentEntity) = CommitmentRecord(
            id = row.id.lowercase(),
            entityName = row.entityName,
            summary = row.summary,
            fullText = row.fullText,
            deadline = row.deadline?.let(WireDate::format),
            dollarAmount = row.dollarAmount?.coerceIn(0.0, MoneyParser.MAXIMUM.toDouble()),
            status = row.status,
            confidence = row.confidenceScore.coerceIn(0, 10),
            aiReasoning = row.aiReasoning,
            source = row.source,
            category = row.category,
            screenshotDate = row.screenshotDate?.let(WireDate::format),
            notes = row.notes,
            customStatusLabel = row.customStatusLabel,
            createdAt = WireDate.format(row.createdAt),
            deletedAt = row.deletedAt?.let(WireDate::format)
        )
    }
}

/** `/rest/v1/entities`. */
@Serializable
data class EntityRecord(
    override val id: String,
    val name: String,
    @SerialName("created_at") val createdAt: String,
    @SerialName("deleted_at") override val deletedAt: String?,
    @SerialName("updated_at") override val updatedAt: String? = null
) : SyncRecord {
    override fun checkDates() {
        super.checkDates()
        WireDate.parse(createdAt)
    }

    fun toEntity() = EntityProfile(
        id = id,
        name = name,
        createdAt = WireDate.parse(createdAt),
        updatedAt = serverUpdatedAt,
        lastSyncedAt = serverUpdatedAt,
        needsSync = false
    )

    companion object {
        fun from(row: EntityProfile) = EntityRecord(
            id = row.id.lowercase(),
            name = row.name,
            createdAt = WireDate.format(row.createdAt),
            deletedAt = row.deletedAt?.let(WireDate::format)
        )
    }
}
