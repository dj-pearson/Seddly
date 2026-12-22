package com.pearsonmedia.seddly.service.notification

import android.content.Context
import androidx.hilt.work.HiltWorker
import androidx.work.CoroutineWorker
import androidx.work.WorkerParameters
import com.pearsonmedia.seddly.data.repository.CommitmentRepository
import com.pearsonmedia.seddly.data.settings.AppSettings
import com.pearsonmedia.seddly.domain.DeadlineRules
import dagger.assisted.Assisted
import dagger.assisted.AssistedInject

/** Posts one deadline reminder, after checking that it still applies. */
@HiltWorker
class DeadlineNotificationWorker @AssistedInject constructor(
    @Assisted appContext: Context,
    @Assisted workerParams: WorkerParameters,
    private val repository: CommitmentRepository,
    private val settings: AppSettings,
    private val notifications: NotificationService
) : CoroutineWorker(appContext, workerParams) {

    override suspend fun doWork(): Result {
        val id = inputData.getString(NotificationScheduler.EXTRA_COMMITMENT_ID) ?: return Result.failure()
        val type = ReminderType.entries.firstOrNull { it.name == inputData.getString(NotificationScheduler.EXTRA_TYPE) }
            ?: return Result.failure()
        repository.refreshOverdue()
        val commitment = repository.getById(id) ?: return Result.success()
        val deadline = commitment.deadline ?: return Result.success()
        val current = settings.current()
        if (!DeadlineRules.isOpen(commitment.status) || !current.remindersEnabled) return Result.success()

        val isPast = DeadlineRules.isPast(deadline)
        when (type) {
            ReminderType.APPROACHING -> if (!isPast) notifications.showDeadlineReminder(commitment, current.appLockEnabled)
            ReminderType.OVERDUE -> if (isPast) notifications.showOverdue(commitment, current.appLockEnabled)
        }
        return Result.success()
    }
}
