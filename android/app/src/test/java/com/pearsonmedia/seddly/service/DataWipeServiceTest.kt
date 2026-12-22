package com.pearsonmedia.seddly.service

import android.app.AlarmManager
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkInfo
import androidx.work.WorkManager
import androidx.work.testing.WorkManagerTestInitHelper
import com.pearsonmedia.seddly.data.local.entity.PrivacyAuditEntry
import com.pearsonmedia.seddly.data.local.entity.ProcessingQueueEntry
import com.pearsonmedia.seddly.data.local.entity.SyncCursor
import com.pearsonmedia.seddly.data.remote.ApiResult
import com.pearsonmedia.seddly.data.settings.SettingsSnapshot
import com.pearsonmedia.seddly.service.billing.BillingService
import com.pearsonmedia.seddly.service.capture.CaptureStore
import com.pearsonmedia.seddly.service.notification.NotificationScheduler
import com.pearsonmedia.seddly.service.notification.NotificationService
import com.pearsonmedia.seddly.service.sync.SyncWorker
import com.pearsonmedia.seddly.support.FakeBackend
import com.pearsonmedia.seddly.support.FakeGateway
import com.pearsonmedia.seddly.support.TestStorage
import com.pearsonmedia.seddly.support.commitment
import com.pearsonmedia.seddly.support.context
import com.pearsonmedia.seddly.support.day
import com.pearsonmedia.seddly.support.runTimed
import io.mockk.coEvery
import io.mockk.mockk
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.first
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Shadows.shadowOf
import java.io.File
import java.time.Duration

/** The real service with a local billing gateway. */
internal fun wipeService(backend: FakeBackend, storage: TestStorage, captures: CaptureStore = CaptureStore(context)): DataWipeService {
    WorkManagerTestInitHelper.initializeTestWorkManager(context)
    val billing = BillingService(FakeGateway(), backend.auth, backend.client, backend.store, {}, CoroutineScope(Dispatchers.Default))
    val scheduler = NotificationScheduler(context, storage.settings, storage.database.commitmentDao())
    return DataWipeService(
        context, storage.database, storage.settings, backend.store, backend.auth, billing, captures, scheduler, NotificationService(context)
    )
}

@RunWith(AndroidJUnit4::class)
class DataWipeServiceTest {
    @get:Rule
    val backend = FakeBackend()

    @get:Rule
    val storage = TestStorage()

    @Test
    fun `everything stored on the device is gone`() = runTimed {
        val wipe = wipeService(backend, storage)
        val work = OneTimeWorkRequestBuilder<SyncWorker>().setInitialDelay(Duration.ofHours(1)).build()
        WorkManager.getInstance(context).enqueue(work)
        backend.signIn()
        backend.auth.load()
        val db = storage.database
        storage.repository.create(commitment(deadline = day(5)))
        NotificationScheduler(context, storage.settings, db.commitmentDao()).reconcileAll()
        db.processingQueueDao().insert(ProcessingQueueEntry(screenshotUri = "content://x"))
        db.privacyAuditDao().insert(PrivacyAuditEntry(eventType = "x", destination = "x", textLengthSent = 1))
        db.syncCursorDao().put(SyncCursor("commitments", "u", 1))
        storage.settings.setAutoScanEnabled(true)
        val source = File(context.cacheDir, "s.png").apply { writeText("x") }
        val copy = (CaptureStore(context).import(android.net.Uri.fromFile(source)) as ApiResult.Success).value
        val export = File(context.cacheDir, "exports/all.csv").apply { parentFile!!.mkdirs(); writeText("x") }

        assertEquals(emptySet<WipeStep>(), wipe.wipe())

        assertTrue(db.commitmentDao().getAllIds().isEmpty())
        assertTrue(db.entityDao().getAll().isEmpty())
        assertEquals(0, db.processingQueueDao().countPending())
        assertTrue(db.privacyAuditDao().observeAll().first().isEmpty())
        assertNull(db.syncCursorDao().get("commitments"))
        assertEquals(SettingsSnapshot(), storage.settings.current())
        assertTrue(backend.store.values.isEmpty())
        assertNull(backend.auth.session.value)
        assertFalse(File(copy.path!!).exists() || export.exists())
        assertTrue(shadowOf(context.getSystemService(AlarmManager::class.java)).scheduledAlarms.isEmpty())
        assertEquals(WorkInfo.State.CANCELLED, WorkManager.getInstance(context).getWorkInfoById(work.id).get()?.state)
    }

    @Test
    fun `a failed step is reported and the others still run`() = runTimed {
        val captures = mockk<CaptureStore>()
        coEvery { captures.deleteAll() } returns false
        storage.repository.create(commitment())
        storage.settings.setOnboardingCompleted()
        assertEquals(setOf(WipeStep.FILES), wipeService(backend, storage, captures).wipe())
        assertTrue(storage.database.commitmentDao().getAllIds().isEmpty())
        assertTrue("Stays in Settings to explain and retry", storage.settings.current().onboardingCompleted)
    }
}
