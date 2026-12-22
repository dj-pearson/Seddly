package com.pearsonmedia.seddly.domain

import kotlinx.coroutines.flow.StateFlow

enum class SubscriptionTier(val value: String) {
    FREE("free"),
    PRO("pro"),
    PRO_PLUS("pro_plus");

    val isAIExtractionEnabled: Boolean get() = this >= PRO
    val isAutoScanEnabled: Boolean get() = this >= PRO
    val isSyncEnabled: Boolean get() = this == PRO_PLUS
    val hasDisputeTools: Boolean get() = this == PRO_PLUS

    /** How far back finished commitments are shown. Null shows everything. */
    val historyDays: Int? get() = when (this) {
        FREE -> 30
        PRO -> 365
        PRO_PLUS -> null
    }
    val maxActiveCommitments: Int get() = if (this == FREE) FREE_ACTIVE_LIMIT else Int.MAX_VALUE

    companion object {
        /** AppConstants.maxFreeCommitments on iOS. */
        const val FREE_ACTIVE_LIMIT = 5

        fun fromValue(value: String?): SubscriptionTier? = entries.firstOrNull { it.value == value }
    }
}

interface TierProvider {
    /** Free until [load] has read the stored tier. For screens. */
    val currentTier: StateFlow<SubscriptionTier>

    /** The tier once it is known. For decisions, which may run before any screen exists. */
    suspend fun load(): SubscriptionTier
}
