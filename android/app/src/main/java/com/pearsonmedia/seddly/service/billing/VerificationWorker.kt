package com.pearsonmedia.seddly.service.billing

import android.content.Context
import androidx.hilt.work.HiltWorker
import androidx.work.BackoffPolicy
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import dagger.assisted.Assisted
import dagger.assisted.AssistedInject
import dagger.hilt.android.qualifiers.ApplicationContext
import java.time.Duration
import javax.inject.Inject
import javax.inject.Singleton

/** Tells the server, and Google Play, about a purchase they could not be told about earlier. */
@HiltWorker
class VerificationWorker @AssistedInject constructor(
    @Assisted appContext: Context,
    @Assisted workerParams: WorkerParameters,
    private val billing: BillingService
) : CoroutineWorker(appContext, workerParams) {
    override suspend fun doWork(): Result {
        if (!billing.refresh()) return Result.retry()
        billing.verify()
        val state = billing.verification.value
        val isUnverified = state is VerificationState.Failed && state.reason.retriesAutomatically
        return if (isUnverified || !billing.isAcknowledged) Result.retry() else Result.success()
    }
}

@Singleton
class VerificationScheduler @Inject constructor(@ApplicationContext private val context: Context) : VerificationRetry {
    // KEEP leaves the running worker, which triggers this too, and its backoff alone.
    override fun schedule() {
        WorkManager.getInstance(context).enqueueUniqueWork(
            "purchase_verification",
            ExistingWorkPolicy.KEEP,
            OneTimeWorkRequestBuilder<VerificationWorker>()
                .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
                .setInitialDelay(Duration.ofSeconds(30))
                .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, Duration.ofSeconds(30))
                .build()
        )
    }
}
