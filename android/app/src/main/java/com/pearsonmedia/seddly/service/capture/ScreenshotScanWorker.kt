package com.pearsonmedia.seddly.service.capture

import android.content.Context
import androidx.hilt.work.HiltWorker
import androidx.work.BackoffPolicy
import androidx.work.CoroutineWorker
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.ExistingWorkPolicy
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import com.pearsonmedia.seddly.data.local.dao.CommitmentDao
import com.pearsonmedia.seddly.data.local.dao.ProcessingQueueDao
import com.pearsonmedia.seddly.data.settings.AppSettings
import com.pearsonmedia.seddly.domain.TierProvider
import com.pearsonmedia.seddly.service.notification.NotificationService
import dagger.assisted.Assisted
import dagger.assisted.AssistedInject
import dagger.hilt.android.qualifiers.ApplicationContext
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import java.time.Duration
import javax.inject.Inject
import javax.inject.Singleton

/** Finds new screenshots and processes them, for Pro users who turned automatic scanning on. */
@HiltWorker
class ScreenshotScanWorker @AssistedInject constructor(
    @Assisted appContext: Context,
    @Assisted workerParams: WorkerParameters,
    private val scanner: ScreenshotScanner,
    private val processor: ScreenshotProcessor,
    private val tier: TierProvider,
    private val settings: AppSettings,
    private val queueDao: ProcessingQueueDao,
    private val commitmentDao: CommitmentDao,
    private val notifications: NotificationService
) : CoroutineWorker(appContext, workerParams) {

    // The periodic and the on-demand run have different names, so WorkManager
    // may start both. The queue expects one worker at a time.
    override suspend fun doWork(): Result = running.withLock {
        if (!tier.load().isAutoScanEnabled) return Result.success()
        if (settings.current().autoScanEnabled) scanner.scan()
        val reviewsBefore = commitmentDao.countNeedingReview()
        val outcome = processor.processPending(shouldStop = { isStopped })
        val newReviews = commitmentDao.countNeedingReview() - reviewsBefore
        if (outcome.readyForReview > 0 || newReviews > 0) {
            notifications.showReviewReady(queueDao.countAwaitingReview() + commitmentDao.countNeedingReview())
        }
        if (outcome.retryLater) Result.retry() else Result.success()
    }

    private companion object {
        val running = Mutex()
    }
}

@Singleton
class ScanScheduler @Inject constructor(@ApplicationContext private val context: Context) {

    fun start() {
        WorkManager.getInstance(context).enqueueUniquePeriodicWork(
            PERIODIC,
            ExistingPeriodicWorkPolicy.KEEP,
            PeriodicWorkRequestBuilder<ScreenshotScanWorker>(Duration.ofMinutes(15))
                .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, Duration.ofSeconds(30))
                .build()
        )
    }

    fun scanNow() {
        WorkManager.getInstance(context).enqueueUniqueWork(
            NOW,
            ExistingWorkPolicy.KEEP,
            OneTimeWorkRequestBuilder<ScreenshotScanWorker>()
                .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, Duration.ofSeconds(30))
                .build()
        )
    }

    fun stop() {
        WorkManager.getInstance(context).cancelUniqueWork(PERIODIC)
        WorkManager.getInstance(context).cancelUniqueWork(NOW)
    }

    private companion object {
        const val PERIODIC = "screenshot_scan"
        const val NOW = "screenshot_scan_now"
    }
}
