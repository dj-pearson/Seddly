package com.pearsonmedia.seddly.service

import android.content.ComponentName
import android.content.pm.PackageManager
import androidx.startup.InitializationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.work.ListenableWorker
import androidx.work.testing.TestListenableWorkerBuilder
import com.pearsonmedia.seddly.SeddlyApplication
import com.pearsonmedia.seddly.service.billing.VerificationWorker
import com.pearsonmedia.seddly.service.capture.ScreenshotScanWorker
import com.pearsonmedia.seddly.service.notification.DeadlineNotificationWorker
import com.pearsonmedia.seddly.service.sync.SyncWorker
import com.pearsonmedia.seddly.support.context
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config

/** Workers are created by name at run time, so nothing else notices when one is not wired up. */
@RunWith(AndroidJUnit4::class)
@Config(application = SeddlyApplication::class)
class WorkerWiringTest {
    @Test
    fun `the app's own factory can create every worker`() {
        val factory = (context as SeddlyApplication).workManagerConfiguration.workerFactory
        listOf<Class<out ListenableWorker>>(
            MaintenanceWorker::class.java, SyncWorker::class.java, VerificationWorker::class.java,
            ScreenshotScanWorker::class.java, DeadlineNotificationWorker::class.java
        ).forEach { type ->
            val worker = TestListenableWorkerBuilder.from(context, type).setWorkerFactory(factory).build()
            assertEquals(type, worker.javaClass)
        }
    }

    @Test
    fun `WorkManager does not start itself with its own factory first`() {
        val provider = context.packageManager.getProviderInfo(
            ComponentName(context, InitializationProvider::class.java), PackageManager.GET_META_DATA
        )
        assertFalse(provider.metaData.keySet().any { it == "androidx.work.WorkManagerInitializer" })
    }
}
