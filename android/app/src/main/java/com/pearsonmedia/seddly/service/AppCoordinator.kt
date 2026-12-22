package com.pearsonmedia.seddly.service

import android.content.Context
import androidx.glance.appwidget.updateAll
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner
import com.pearsonmedia.seddly.data.local.dao.CommitmentDao
import com.pearsonmedia.seddly.data.repository.CommitmentRepository
import com.pearsonmedia.seddly.data.settings.AppSettings
import com.pearsonmedia.seddly.di.ApplicationScope
import com.pearsonmedia.seddly.service.auth.AuthService
import com.pearsonmedia.seddly.service.billing.BillingService
import com.pearsonmedia.seddly.service.capture.ScanScheduler
import com.pearsonmedia.seddly.service.notification.NotificationService
import com.pearsonmedia.seddly.service.sync.SyncScheduler
import com.pearsonmedia.seddly.ui.widget.SeddlyWidget
import dagger.hilt.android.qualifiers.ApplicationContext
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch
import javax.inject.Inject
import javax.inject.Singleton

/** Process-wide behaviour that belongs to no screen. */
@Singleton
class AppCoordinator @Inject constructor(
    @ApplicationContext private val context: Context,
    @ApplicationScope private val scope: CoroutineScope,
    private val billing: BillingService,
    private val auth: AuthService,
    private val settings: AppSettings,
    private val repository: CommitmentRepository,
    private val commitmentDao: CommitmentDao,
    private val notifications: NotificationService,
    private val syncScheduler: SyncScheduler,
    private val scanScheduler: ScanScheduler
) : DefaultLifecycleObserver {

    fun start() {
        notifications.createChannels()
        MaintenanceWorker.scheduleDaily(context)
        billing.start()
        scope.launch {
            // Read the stored tier first, or every start would briefly look like
            // the free plan and cancel the background work.
            billing.load()
            launch {
                combine(billing.currentTier, auth.session) { tier, session ->
                    (session?.isAnonymous == false) to tier.isSyncEnabled
                }.distinctUntilChanged().collect { (isSignedIn, isSyncEnabled) ->
                    if (!isSignedIn) return@collect syncScheduler.stop()
                    if (isSyncEnabled) syncScheduler.startPeriodic() else syncScheduler.stopPeriodic()
                    syncScheduler.requestSync()
                }
            }
            launch {
                combine(billing.currentTier, settings.snapshot) { tier, current ->
                    tier.isAutoScanEnabled && current.autoScanEnabled
                }.distinctUntilChanged().collect { enabled ->
                    if (enabled) {
                        scanScheduler.start()
                        scanScheduler.scanNow()
                    } else {
                        scanScheduler.stop()
                    }
                }
            }
        }
        scope.launch {
            combine(commitmentDao.observeOpenForWidget(), settings.snapshot.map { it.appLockEnabled }, ::Pair)
                .distinctUntilChanged().collect { SeddlyWidget().updateAll(context) }
        }
    }

    /** The app came to the foreground. */
    override fun onStart(owner: LifecycleOwner) {
        scope.launch {
            repository.refreshOverdue()
            billing.refresh()
            syncScheduler.requestSync()
            if (billing.load().isAutoScanEnabled && settings.current().autoScanEnabled) scanScheduler.scanNow()
        }
    }
}
