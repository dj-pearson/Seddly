package com.pearsonmedia.seddly.ui

import androidx.annotation.StringRes
import com.pearsonmedia.seddly.R
import com.pearsonmedia.seddly.data.local.entity.CommitmentCategory
import com.pearsonmedia.seddly.data.local.entity.CommitmentSource
import com.pearsonmedia.seddly.data.local.entity.CommitmentStatus

@get:StringRes
val CommitmentStatus.label: Int
    get() = when (this) {
        CommitmentStatus.PENDING -> R.string.status_pending
        CommitmentStatus.FULFILLED -> R.string.status_fulfilled
        CommitmentStatus.OVERDUE -> R.string.status_overdue
        CommitmentStatus.DISPUTED -> R.string.status_disputed
        CommitmentStatus.DISMISSED -> R.string.status_dismissed
    }

@get:StringRes
val CommitmentCategory.label: Int
    get() = when (this) {
        CommitmentCategory.HOUSING -> R.string.category_housing
        CommitmentCategory.FREELANCE -> R.string.category_freelance
        CommitmentCategory.PURCHASES -> R.string.category_purchases
        CommitmentCategory.PERSONAL -> R.string.category_personal
        CommitmentCategory.MEDICAL -> R.string.category_medical
        CommitmentCategory.INSURANCE -> R.string.category_insurance
        CommitmentCategory.UNCATEGORIZED -> R.string.category_uncategorized
    }

@get:StringRes
val CommitmentSource.label: Int
    get() = when (this) {
        CommitmentSource.AUTO -> R.string.source_auto
        CommitmentSource.MANUAL -> R.string.source_manual
        CommitmentSource.SHARE_SHEET -> R.string.source_share
    }
