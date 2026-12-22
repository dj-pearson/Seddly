package com.pearsonmedia.seddly.data.local.entity

import androidx.room.ColumnInfo
import androidx.room.Entity
import androidx.room.Index
import androidx.room.PrimaryKey
import com.pearsonmedia.seddly.domain.DeadlineRules
import java.util.UUID

/**
 * Room entity representing a tracked commitment extracted from screenshots or entered manually.
 * Mirrors the iOS LocalCommitment SwiftData model.
 */
@Entity(
    tableName = "commitments",
    indices = [
        Index(value = ["status", "deadline"]),
        Index(value = ["entity_name"]),
        Index(value = ["needs_sync"]),
        Index(value = ["created_at"]),
        Index(value = ["needs_review"])
    ]
)
data class CommitmentEntity(
    @PrimaryKey
    val id: String = UUID.randomUUID().toString(),

    @ColumnInfo(name = "entity_name")
    val entityName: String,

    val summary: String,

    @ColumnInfo(name = "full_text")
    val fullText: String = "",

    val deadline: Long? = null,

    @ColumnInfo(name = "dollar_amount")
    val dollarAmount: Double? = null,

    val status: String = CommitmentStatus.PENDING.value,

    /** 0-10 on every platform. Manual entries are 10. */
    @ColumnInfo(name = "confidence_score")
    val confidenceScore: Int = 0,

    @ColumnInfo(name = "ai_reasoning")
    val aiReasoning: String? = null,

    val source: String = CommitmentSource.MANUAL.value,

    @ColumnInfo(name = "commitment_type")
    val commitmentType: String? = null,

    val category: String = CommitmentCategory.UNCATEGORIZED.value,

    @ColumnInfo(name = "screenshot_uri")
    val screenshotUri: String? = null,

    @ColumnInfo(name = "screenshot_date")
    val screenshotDate: Long? = null,

    val notes: String? = null,

    /** Extracted with medium confidence: kept out of the ledger until the user keeps or dismisses it. */
    @ColumnInfo(name = "needs_review", defaultValue = "0")
    val needsReview: Boolean = false,

    /** True until the server holds this version. Always true for people who never sync. */
    @ColumnInfo(name = "needs_sync", defaultValue = "1")
    val needsSync: Boolean = true,

    /** Server `updated_at` of the last version exchanged, or null if the server never saw this row. */
    @ColumnInfo(name = "last_synced_at")
    val lastSyncedAt: Long? = null,

    /** When it was marked fulfilled on this device, for the weekly and streak figures. */
    @ColumnInfo(name = "fulfilled_at")
    val fulfilledAt: Long? = null,

    @ColumnInfo(name = "custom_status_label")
    val customStatusLabel: String? = null,

    @ColumnInfo(name = "workflow_id")
    val workflowId: String? = null,

    /** Hidden from the ledger until then. Only on this device: the server has no column for it. */
    @ColumnInfo(name = "snoozed_until")
    val snoozedUntil: Long? = null,

    @ColumnInfo(name = "created_at")
    val createdAt: Long = System.currentTimeMillis(),

    @ColumnInfo(name = "updated_at")
    val updatedAt: Long = System.currentTimeMillis(),

    @ColumnInfo(name = "deleted_at")
    val deletedAt: Long? = null
) {
    val isOverdue: Boolean get() = DeadlineRules.isOverdue(status, deadline)

    fun isSnoozed(now: Long = System.currentTimeMillis()): Boolean =
        DeadlineRules.isOpen(status) && snoozedUntil != null && snoozedUntil > now

    val urgencyLevel: UrgencyLevel get() = DeadlineRules.urgency(status, deadline)
}

enum class CommitmentStatus(val value: String) {
    PENDING("pending"),
    FULFILLED("fulfilled"),
    OVERDUE("overdue"),
    DISPUTED("disputed"),
    DISMISSED("dismissed");

    companion object {
        fun fromValue(value: String): CommitmentStatus =
            entries.firstOrNull { it.value == value } ?: PENDING
    }
}

enum class CommitmentType(val value: String) {
    FIRM_PROMISE("firm_promise"),
    SOFT_COMMITMENT("soft_commitment"),
    INFORMATIONAL("informational"),
    IRRELEVANT("irrelevant");

    companion object {
        fun fromValue(value: String): CommitmentType? =
            entries.firstOrNull { it.value == value }
    }
}

enum class CommitmentSource(val value: String) {
    AUTO("auto"),
    MANUAL("manual"),
    SHARE_SHEET("share_sheet");

    companion object {
        fun fromValue(value: String): CommitmentSource =
            entries.firstOrNull { it.value == value } ?: MANUAL
    }
}

enum class CommitmentCategory(val value: String) {
    HOUSING("housing"),
    FREELANCE("freelance"),
    PURCHASES("purchases"),
    PERSONAL("personal"),
    MEDICAL("medical"),
    INSURANCE("insurance"),
    UNCATEGORIZED("uncategorized");

    companion object {
        fun fromValue(value: String): CommitmentCategory =
            entries.firstOrNull { it.value == value } ?: UNCATEGORIZED
    }
}

enum class UrgencyLevel {
    OVERDUE, APPROACHING, SAFE, NONE
}
