package com.pearsonmedia.seddly.service

import android.content.Context
import android.util.Log
import androidx.work.WorkManager
import androidx.work.await
import com.pearsonmedia.seddly.data.local.SeddlyDatabase
import com.pearsonmedia.seddly.data.settings.AppSettings
import com.pearsonmedia.seddly.service.auth.AuthService
import com.pearsonmedia.seddly.service.auth.SecureStore
import com.pearsonmedia.seddly.service.billing.BillingService
import com.pearsonmedia.seddly.service.capture.CaptureStore
import com.pearsonmedia.seddly.service.export.ExportFiles
import com.pearsonmedia.seddly.service.notification.NotificationScheduler
import com.pearsonmedia.seddly.service.notification.NotificationService
import dagger.hilt.android.qualifiers.ApplicationContext
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import javax.inject.Inject
import javax.inject.Singleton

enum class WipeStep { BACKGROUND_WORK, REMINDERS, DATABASE, FILES, PREFERENCES, SIGN_IN }

/**
 * "Delete All Data": removes everything Seddly stored on this device. Each
 * step runs even if an earlier one failed, and what failed is reported.
 */
@Singleton
class DataWipeService @Inject constructor(
    @ApplicationContext private val context: Context,
    private val database: SeddlyDatabase,
    private val settings: AppSettings,
    private val storage: SecureStore,
    private val auth: AuthService,
    private val billing: BillingService,
    private val captures: CaptureStore,
    private val scheduler: NotificationScheduler,
    private val notifications: NotificationService
) {
    /** Empty when everything is gone. */
    suspend fun wipe(): Set<WipeStep> {
        val failed = mutableSetOf<WipeStep>()
        suspend fun step(step: WipeStep, action: suspend () -> Boolean) {
            val done = try {
                action()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                Log.e(TAG, "Delete all data: $step failed", e)
                false
            }
            if (!done) failed += step
        }

        // Work first, so nothing writes rows back while they are being removed.
        step(WipeStep.BACKGROUND_WORK) {
            WorkManager.getInstance(context).cancelAllWork().await()
            true
        }
        // Signed out next, so a sync already running cannot write rows back.
        step(WipeStep.SIGN_IN) {
            auth.signOut()
            withContext(Dispatchers.IO) { storage.clearAll() }
            true
        }
        // Alarms are found through the rows, so they go before the database.
        step(WipeStep.REMINDERS) {
            scheduler.cancelAll()
            notifications.cancelAll()
            true
        }
        step(WipeStep.DATABASE) {
            withContext(Dispatchers.IO) { database.clearAllTables() }
            true
        }
        step(WipeStep.FILES) {
            val exports = withContext(Dispatchers.IO) {
                File(context.cacheDir, ExportFiles.DIRECTORY).let { !it.exists() || it.deleteRecursively() }
            }
            captures.deleteAll() && exports
        }
        step(WipeStep.PREFERENCES) {
            // Starting over with the introduction would hide that something is left.
            settings.clear(keepIntroductionDone = failed.isNotEmpty())
            true
        }
        // A subscription belongs to the Google Play account and carries on. Last,
        // because presenting it to the server again stores a new identity.
        billing.reset()
        MaintenanceWorker.scheduleDaily(context)
        return failed
    }

    private companion object {
        const val TAG = "DataWipeService"
    }
}
