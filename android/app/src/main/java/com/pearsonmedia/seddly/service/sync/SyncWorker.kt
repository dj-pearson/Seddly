package com.pearsonmedia.seddly.service.sync

import android.content.Context
import androidx.hilt.work.HiltWorker
import androidx.work.BackoffPolicy
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import com.pearsonmedia.seddly.data.repository.SyncRequester
import com.pearsonmedia.seddly.domain.TierProvider
import dagger.assisted.Assisted
import dagger.assisted.AssistedInject
import dagger.hilt.android.qualifiers.ApplicationContext
import java.time.Duration
import javax.inject.Inject
import javax.inject.Singleton

@HiltWorker
class SyncWorker @AssistedInject constructor(
    @Assisted appContext: Context,
    @Assisted workerParams: WorkerParameters,
    private val syncService: SyncService
) : CoroutineWorker(appContext, workerParams) {
    override suspend fun doWork(): Result = when (val result = syncService.sync()) {
        is SyncResult.Success, SyncResult.NotEligible -> Result.success()
        is SyncResult.Failed -> if (result.reason.retriesAutomatically) Result.retry() else Result.failure()
    }
}

/** Runs sync in the background. Schedules nothing below Pro+, so other tiers stay off the network. */
@Singleton
class SyncScheduler @Inject constructor(
    @ApplicationContext private val context: Context,
    private val tier: TierProvider
) : SyncRequester {
    private val online = Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build()

    override fun requestSync() {
        if (!tier.currentTier.value.isSyncEnabled) return
        // The delay gathers a burst of edits into one run. Replacing a running sync
        // is safe: pages and batches commit whole, and repeating one changes nothing.
        WorkManager.getInstance(context).enqueueUniqueWork(
            ONE_TIME,
            ExistingWorkPolicy.REPLACE,
            OneTimeWorkRequestBuilder<SyncWorker>()
                .setConstraints(online)
                .setInitialDelay(DEBOUNCE)
                .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, Duration.ofSeconds(30))
                .build()
        )
    }

    fun startPeriodic() {
        WorkManager.getInstance(context).enqueueUniquePeriodicWork(
            PERIODIC,
            ExistingPeriodicWorkPolicy.KEEP,
            PeriodicWorkRequestBuilder<SyncWorker>(Duration.ofHours(6)).setConstraints(online).build()
        )
    }

    fun stop() {
        WorkManager.getInstance(context).cancelUniqueWork(PERIODIC)
        WorkManager.getInstance(context).cancelUniqueWork(ONE_TIME)
    }

    private companion object {
        const val ONE_TIME = "sync_now"
        const val PERIODIC = "sync_periodic"
        val DEBOUNCE: Duration = Duration.ofSeconds(5)
    }
}
