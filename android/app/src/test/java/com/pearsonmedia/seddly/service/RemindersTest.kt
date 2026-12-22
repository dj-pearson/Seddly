package com.pearsonmedia.seddly.service

import android.Manifest
import android.app.AlarmManager
import android.app.Application
import android.app.NotificationManager
import android.content.Context
import android.content.pm.PackageManager
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.work.ListenableWorker
import androidx.work.WorkerFactory
import androidx.work.WorkerParameters
import androidx.work.testing.TestListenableWorkerBuilder
import androidx.work.workDataOf
import com.pearsonmedia.seddly.R
import com.pearsonmedia.seddly.data.local.entity.CommitmentStatus
import com.pearsonmedia.seddly.data.repository.CommitmentRepository
import com.pearsonmedia.seddly.domain.DeadlineRules
import com.pearsonmedia.seddly.service.notification.DeadlineNotificationWorker
import com.pearsonmedia.seddly.service.notification.NotificationScheduler
import com.pearsonmedia.seddly.service.notification.NotificationService
import com.pearsonmedia.seddly.support.TestStorage
import com.pearsonmedia.seddly.support.commitment
import com.pearsonmedia.seddly.support.context
import com.pearsonmedia.seddly.support.day
import com.pearsonmedia.seddly.support.runTimed
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Shadows.shadowOf

@RunWith(AndroidJUnit4::class)
class RemindersTest {
    @get:Rule
    val storage = TestStorage()

    private val alarms get() = shadowOf(context.getSystemService(AlarmManager::class.java)).scheduledAlarms
    private val shown get() = shadowOf(context.getSystemService(NotificationManager::class.java)).allNotifications
    private val scheduler by lazy { NotificationScheduler(context, storage.settings, storage.database.commitmentDao()) }
    private val repository by lazy { CommitmentRepository(storage.database, storage.tier, scheduler) {} }
    private val notifications by lazy { NotificationService(context).also { it.createChannels() } }

    private suspend fun fire(id: String, type: String): ListenableWorker.Result =
        TestListenableWorkerBuilder<DeadlineNotificationWorker>(
            context, inputData = workDataOf(NotificationScheduler.EXTRA_COMMITMENT_ID to id, NotificationScheduler.EXTRA_TYPE to type)
        ).setWorkerFactory(object : WorkerFactory() {
            override fun createWorker(appContext: Context, workerClassName: String, workerParameters: WorkerParameters) =
                DeadlineNotificationWorker(appContext, workerParameters, repository, storage.settings, notifications)
        }).build().doWork()

    @Test
    fun `alarms follow the commitment through its whole life`() = runTimed {
        repository.create(commitment(id = "a", deadline = day(5)))
        repository.create(commitment(id = "b", deadline = day(5)))
        val plan = DeadlineRules.reminderPlan("pending", day(5))
        assertEquals(listOf(plan.approaching, plan.approaching, plan.overdue, plan.overdue), alarms.map { it.triggerAtMs }.sorted())

        repository.update("a") { it.copy(deadline = day(8)) }
        assertEquals(4, alarms.size)
        repository.updateStatus("a", CommitmentStatus.FULFILLED)
        assertEquals(2, alarms.size)
        repository.updateStatus("a", CommitmentStatus.PENDING)
        assertEquals(4, alarms.size)
        repository.delete("a")
        assertEquals(2, alarms.size)
        repository.update("b") { it.copy(deadline = null) }
        assertEquals(0, alarms.size)
    }

    @Test
    fun `turning reminders off cancels them and on restores them`() = runTimed {
        repository.create(commitment(deadline = day(5)))
        storage.settings.setRemindersEnabled(false)
        scheduler.reconcileAll()
        assertEquals(0, alarms.size)
        storage.settings.setRemindersEnabled(true)
        scheduler.reconcileAll()
        assertEquals(2, alarms.size)
        scheduler.cancelAll()
        assertEquals(0, alarms.size)
    }

    @Test
    fun `far-off deadlines wait until they are within reach`() = runTimed {
        repository.create(commitment(deadline = day(200)))
        assertEquals(0, alarms.size)
    }

    @Test
    fun `a reminder is checked again before it is shown`() = runTimed {
        repository.create(commitment(id = "a", deadline = day(1)))
        fire("a", "APPROACHING")
        assertEquals("No permission, no notification", 0, shown.size)

        shadowOf(context as Application).grantPermissions(Manifest.permission.POST_NOTIFICATIONS)
        fire("a", "OVERDUE")
        assertEquals("Not overdue yet", 0, shown.size)
        fire("a", "APPROACHING")
        assertEquals(1, shown.size)
        repository.updateStatus("a", CommitmentStatus.FULFILLED)
        context.getSystemService(NotificationManager::class.java).cancelAll()
        assertEquals(ListenableWorker.Result.success(), fire("a", "APPROACHING"))
        assertEquals(0, shown.size)
    }

    @Test
    fun `no exact-alarm permission is declared`() {
        val info = context.packageManager.getPackageInfo(context.packageName, PackageManager.GET_PERMISSIONS)
        val declared = info.requestedPermissions.orEmpty().toList()
        assertTrue(Manifest.permission.POST_NOTIFICATIONS in declared)
        assertFalse(declared.any { "EXACT_ALARM" in it })
    }

    @Test
    fun `with the app lock on a reminder names nobody`() = runTimed {
        shadowOf(context as Application).grantPermissions(Manifest.permission.POST_NOTIFICATIONS)
        repository.create(commitment(id = "a", entityName = "Priya", summary = "Pay it back", deadline = day(1)))
        fire("a", "APPROACHING")
        assertTrue("Priya" in shown.single().extras.getCharSequence("android.text").toString())
        context.getSystemService(NotificationManager::class.java).cancelAll()

        storage.settings.setAppLockEnabled(true)
        fire("a", "APPROACHING")
        val hidden = shown.single().extras
        assertEquals(context.getString(R.string.notification_due_tomorrow), hidden.getCharSequence("android.title").toString())
        listOf("android.text", "android.bigText").forEach {
            assertEquals(context.getString(R.string.notification_locked_text), hidden.getCharSequence(it).toString())
        }
    }
}
