package com.pearsonmedia.seddly.service

import android.content.Context
import androidx.hilt.work.HiltWorker
import androidx.work.CoroutineWorker
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.ExistingWorkPolicy
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import com.pearsonmedia.seddly.data.local.dao.CommitmentDao
import com.pearsonmedia.seddly.data.local.dao.ProcessingQueueDao
import com.pearsonmedia.seddly.data.repository.CommitmentRepository
import com.pearsonmedia.seddly.service.capture.CaptureStore
import com.pearsonmedia.seddly.service.notification.NotificationScheduler
import dagger.assisted.Assisted
import dagger.assisted.AssistedInject
import java.time.Duration
import java.time.ZonedDateTime

/** Daily upkeep, all on the device: overdue status, reminders and leftover files. */
@HiltWorker
class MaintenanceWorker @AssistedInject constructor(
    @Assisted appContext: Context,
    @Assisted workerParams: WorkerParameters,
    private val repository: CommitmentRepository,
    private val scheduler: NotificationScheduler,
    private val commitmentDao: CommitmentDao,
    private val queueDao: ProcessingQueueDao,
    private val captures: CaptureStore
) : CoroutineWorker(appContext, workerParams) {

    override suspend fun doWork(): Result {
        repository.refreshOverdue()
        scheduler.reconcileAll()
        repository.purgeTombstones()
        queueDao.clearFinishedText()
        captures.deleteUnreferenced(commitmentDao.getScreenshotUris())
        return Result.success()
    }

    companion object {
        private const val DAILY = "maintenance_daily"
        private const val NOW = "maintenance_now"

        /** First run just after midnight, when deadlines turn overdue. */
        fun scheduleDaily(context: Context) {
            val now = ZonedDateTime.now()
            val firstRun = now.toLocalDate().plusDays(1).atStartOfDay(now.zone).plusMinutes(5)
            WorkManager.getInstance(context).enqueueUniquePeriodicWork(
                DAILY,
                ExistingPeriodicWorkPolicy.KEEP,
                PeriodicWorkRequestBuilder<MaintenanceWorker>(Duration.ofDays(1))
                    .setInitialDelay(Duration.between(now, firstRun))
                    .build()
            )
        }

        fun runNow(context: Context) {
            WorkManager.getInstance(context).enqueueUniqueWork(
                NOW,
                ExistingWorkPolicy.REPLACE,
                OneTimeWorkRequestBuilder<MaintenanceWorker>().build()
            )
        }
    }
}
