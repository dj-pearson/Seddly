package com.pearsonmedia.seddly.service.notification

import android.Manifest
import android.annotation.SuppressLint
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import androidx.core.net.toUri
import com.pearsonmedia.seddly.R
import com.pearsonmedia.seddly.data.local.entity.CommitmentEntity
import com.pearsonmedia.seddly.domain.DeadlineRules
import com.pearsonmedia.seddly.ui.MainActivity
import dagger.hilt.android.qualifiers.ApplicationContext
import javax.inject.Inject
import javax.inject.Singleton

/** Posts local notifications. Nothing here talks to a push service. */
@Singleton
class NotificationService @Inject constructor(
    @ApplicationContext private val context: Context
) {
    private val manager = NotificationManagerCompat.from(context)

    fun createChannels() {
        context.getSystemService(NotificationManager::class.java).createNotificationChannels(
            listOf(
                NotificationChannel(
                    CHANNEL_DEADLINES,
                    context.getString(R.string.channel_deadlines),
                    NotificationManager.IMPORTANCE_HIGH
                ).apply { description = context.getString(R.string.channel_deadlines_description) },
                NotificationChannel(
                    CHANNEL_PROCESSING,
                    context.getString(R.string.channel_processing),
                    NotificationManager.IMPORTANCE_LOW
                ).apply { description = context.getString(R.string.channel_processing_description) }
            )
        )
    }

    /** False when permission is missing or notifications are switched off for the app. */
    fun canNotify(): Boolean = manager.areNotificationsEnabled() &&
        (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED)

    /** [isPrivate] leaves out names and promises, for people who lock the app. */
    fun showDeadlineReminder(commitment: CommitmentEntity, isPrivate: Boolean) {
        val days = commitment.deadline?.let { DeadlineRules.daysUntil(it) } ?: return
        val title = when (days) {
            0L -> R.string.notification_due_today
            1L -> R.string.notification_due_tomorrow
            else -> R.string.notification_due_soon
        }
        showCommitment(commitment, title, isPrivate)
    }

    fun showOverdue(commitment: CommitmentEntity, isPrivate: Boolean) =
        showCommitment(commitment, R.string.notification_overdue, isPrivate)

    fun showReviewReady(count: Int) {
        if (count <= 0) return
        post(
            TAG_REVIEW, CHANNEL_PROCESSING,
            title = context.resources.getQuantityString(R.plurals.notification_review_title, count, count),
            text = context.getString(R.string.notification_review_text),
            link = "seddly://review"
        )
    }

    fun cancelAll() = manager.cancelAll()

    private fun showCommitment(commitment: CommitmentEntity, title: Int, isPrivate: Boolean) = post(
        tag = commitment.id,
        channel = CHANNEL_DEADLINES,
        title = context.getString(title),
        text = if (isPrivate) context.getString(R.string.notification_locked_text)
        else context.getString(R.string.notification_commitment_text, commitment.entityName, commitment.summary),
        link = "seddly://commitment/${commitment.id}"
    )

    @SuppressLint("MissingPermission") // canNotify() checks it.
    private fun post(tag: String, channel: String, title: String, text: String, link: String) {
        if (!canNotify()) return
        val open = PendingIntent.getActivity(
            context,
            0,
            Intent(context, MainActivity::class.java)
                .setAction(Intent.ACTION_VIEW)
                .setData(link.toUri())
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        manager.notify(
            tag,
            0,
            NotificationCompat.Builder(context, channel)
                .setSmallIcon(R.drawable.ic_notification)
                .setContentTitle(title)
                .setContentText(text)
                .setStyle(NotificationCompat.BigTextStyle().bigText(text))
                // Names and promises stay hidden on a locked screen.
                .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
                .setContentIntent(open)
                .setAutoCancel(true)
                .build()
        )
    }

    companion object {
        const val CHANNEL_DEADLINES = "seddly_deadlines"
        const val CHANNEL_PROCESSING = "seddly_processing"
        private const val TAG_REVIEW = "review"
    }
}
