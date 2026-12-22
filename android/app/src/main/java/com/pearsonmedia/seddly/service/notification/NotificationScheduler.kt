package com.pearsonmedia.seddly.service.notification

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log
import androidx.core.net.toUri
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.workDataOf
import com.pearsonmedia.seddly.data.local.dao.CommitmentDao
import com.pearsonmedia.seddly.data.local.entity.CommitmentEntity
import com.pearsonmedia.seddly.data.repository.ReminderScheduler
import com.pearsonmedia.seddly.data.settings.AppSettings
import com.pearsonmedia.seddly.domain.DeadlineRules
import dagger.hilt.android.qualifiers.ApplicationContext
import java.util.concurrent.TimeUnit
import javax.inject.Inject
import javax.inject.Singleton

enum class ReminderType { APPROACHING, OVERDUE }

/**
 * Deadline reminders as inexact alarms: a reminder may drift by some minutes,
 * and exact alarms are reserved by Play policy for clocks and calendars.
 */
@Singleton
class NotificationScheduler @Inject constructor(
    @ApplicationContext private val context: Context,
    private val settings: AppSettings,
    private val commitmentDao: CommitmentDao
) : ReminderScheduler {
    private val alarms = context.getSystemService(AlarmManager::class.java)

    /** Always cancels first, so any change of date or status leaves the right alarms. */
    override suspend fun reconcile(commitment: CommitmentEntity) {
        cancel(commitment.id)
        if (commitment.deletedAt != null || commitment.needsReview || !settings.current().remindersEnabled) return
        val plan = DeadlineRules.reminderPlan(commitment.status, commitment.deadline)
        plan.approaching?.let { schedule(commitment.id, ReminderType.APPROACHING, it) }
        plan.overdue?.let { schedule(commitment.id, ReminderType.OVERDUE, it) }
    }

    override suspend fun cancel(commitmentId: String) {
        ReminderType.entries.forEach { alarms.cancel(pendingIntent(commitmentId, it)) }
    }

    /** After a reboot, an update, a clock change, a settings change, and once a day. */
    suspend fun reconcileAll() {
        commitmentDao.getOpenWithDeadline().forEach { reconcile(it) }
    }

    suspend fun cancelAll() {
        commitmentDao.getAllIds().forEach { cancel(it) }
    }

    private fun schedule(commitmentId: String, type: ReminderType, at: Long) {
        // Android allows 500 alarms per app. The daily maintenance run adds the
        // ones further out when they come within reach.
        if (at - System.currentTimeMillis() > HORIZON_MS) return
        try {
            alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, pendingIntent(commitmentId, type))
        } catch (e: IllegalStateException) {
            Log.w(TAG, "Alarm limit reached; the daily run will try again", e)
        }
    }

    // The data URI makes each PendingIntent distinct. Request codes derived from
    // a hash could collide and silently replace another commitment's reminder.
    private fun pendingIntent(commitmentId: String, type: ReminderType): PendingIntent = PendingIntent.getBroadcast(
        context,
        0,
        Intent(context, DeadlineAlarmReceiver::class.java)
            .setData("seddly-reminder://${type.name.lowercase()}/$commitmentId".toUri())
            .putExtra(EXTRA_COMMITMENT_ID, commitmentId)
            .putExtra(EXTRA_TYPE, type.name),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
    )

    companion object {
        private const val TAG = "NotificationScheduler"
        const val EXTRA_COMMITMENT_ID = "commitment_id"
        const val EXTRA_TYPE = "reminder_type"
        val HORIZON_MS = TimeUnit.DAYS.toMillis(45)
    }
}

/** Hands the alarm to WorkManager, which survives the short life of a broadcast. */
class DeadlineAlarmReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val commitmentId = intent.getStringExtra(NotificationScheduler.EXTRA_COMMITMENT_ID) ?: return
        val type = intent.getStringExtra(NotificationScheduler.EXTRA_TYPE) ?: return
        WorkManager.getInstance(context).enqueue(
            OneTimeWorkRequestBuilder<DeadlineNotificationWorker>()
                .setInputData(
                    workDataOf(
                        NotificationScheduler.EXTRA_COMMITMENT_ID to commitmentId,
                        NotificationScheduler.EXTRA_TYPE to type
                    )
                )
                .build()
        )
    }
}
