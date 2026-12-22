package com.pearsonmedia.seddly.ui.screens.settings

import android.app.Activity
import androidx.annotation.StringRes
import androidx.fragment.app.FragmentActivity
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.pearsonmedia.seddly.R
import com.pearsonmedia.seddly.data.remote.ApiResult
import com.pearsonmedia.seddly.data.remote.ServiceFailure
import com.pearsonmedia.seddly.data.settings.AppSettings
import com.pearsonmedia.seddly.data.settings.SettingsSnapshot
import com.pearsonmedia.seddly.di.ApplicationScope
import com.pearsonmedia.seddly.domain.SubscriptionTier
import com.pearsonmedia.seddly.service.DataWipeService
import com.pearsonmedia.seddly.service.WipeStep
import com.pearsonmedia.seddly.service.account.AccountDeletionService
import com.pearsonmedia.seddly.service.ai.AIExtractionService
import com.pearsonmedia.seddly.service.auth.AuthService
import com.pearsonmedia.seddly.service.auth.GoogleSignInService
import com.pearsonmedia.seddly.service.auth.Session
import com.pearsonmedia.seddly.service.auth.SignInResult
import com.pearsonmedia.seddly.service.billing.BillingService
import com.pearsonmedia.seddly.service.capture.ImageLibrary
import com.pearsonmedia.seddly.service.capture.PhotoAccess
import com.pearsonmedia.seddly.service.capture.ScanScheduler
import com.pearsonmedia.seddly.service.notification.NotificationScheduler
import com.pearsonmedia.seddly.service.notification.NotificationService
import com.pearsonmedia.seddly.service.security.AppLock
import com.pearsonmedia.seddly.service.security.UnlockResult
import com.pearsonmedia.seddly.service.sync.SyncResult
import com.pearsonmedia.seddly.service.sync.SyncService
import com.pearsonmedia.seddly.ui.UserMessage
import com.pearsonmedia.seddly.ui.UserMessages
import dagger.hilt.android.lifecycle.HiltViewModel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import javax.inject.Inject

/** What the last action did. Shown until the next one. */
data class SettingsActivityState(
    val isSyncing: Boolean = false,
    val syncFailure: ServiceFailure? = null,
    val signIn: SignInResult? = null,
    val isDeleting: Boolean = false,
    /** The last deletion left something on this phone. After a complete one the app starts over. */
    val isWipeIncomplete: Boolean = false,
    /** Why the account still exists. Nothing on this phone was deleted then. */
    val accountFailure: ServiceFailure? = null,
    val lockProblem: String? = null,
    val isLockAvailable: Boolean = false,
    val photoAccess: PhotoAccess = PhotoAccess.NONE,
    val canNotify: Boolean = false
)

data class SettingsUiState(
    val tier: SubscriptionTier = SubscriptionTier.FREE,
    val settings: SettingsSnapshot = SettingsSnapshot(),
    /** The Google account, or null. An anonymous identity is an implementation detail. */
    val account: Session? = null,
    /** True for that identity too: the server holds something that can be deleted. */
    val hasServerData: Boolean = false,
    val isSignInAvailable: Boolean = false,
    val isAiAvailable: Boolean = false,
    val activity: SettingsActivityState = SettingsActivityState()
)

@HiltViewModel
class SettingsViewModel @Inject constructor(
    private val settings: AppSettings,
    private val auth: AuthService,
    private val google: GoogleSignInService,
    private val syncService: SyncService,
    private val wipe: DataWipeService,
    private val library: ImageLibrary,
    private val notifications: NotificationService,
    private val scheduler: NotificationScheduler,
    private val scans: ScanScheduler,
    private val ai: AIExtractionService,
    private val lock: AppLock,
    private val accountDeletion: AccountDeletionService,
    private val messages: UserMessages,
    @ApplicationScope private val appScope: CoroutineScope,
    billing: BillingService
) : ViewModel() {

    private val activity = MutableStateFlow(SettingsActivityState())

    val uiState: StateFlow<SettingsUiState> = combine(
        billing.currentTier, settings.snapshot, auth.session, activity
    ) { tier, snapshot, session, activity ->
        SettingsUiState(
            tier = tier,
            settings = snapshot,
            account = session?.takeUnless { it.isAnonymous },
            hasServerData = session != null,
            isSignInAvailable = google.isAvailable,
            isAiAvailable = ai.isConfigured,
            activity = activity
        )
    }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), SettingsUiState())

    /** Permissions can change in system settings while the app is in the background. */
    fun refreshPermissions() = activity.update {
        it.copy(photoAccess = library.access(), canNotify = notifications.canNotify(), isLockAvailable = lock.isAvailable())
    }

    /** Turning it on also starts a first scan; see AppCoordinator. */
    fun setAutoScan(enabled: Boolean) {
        viewModelScope.launch { settings.setAutoScanEnabled(enabled) }
    }

    fun setAutoAnalyze(enabled: Boolean) {
        viewModelScope.launch { settings.setAutoAnalyzeEnabled(enabled) }
    }

    fun scanNow() = scans.scanNow()

    fun setReminders(enabled: Boolean) {
        viewModelScope.launch {
            settings.setRemindersEnabled(enabled)
            scheduler.reconcileAll()
        }
    }

    fun signIn(host: Activity) {
        activity.update { it.copy(signIn = null, syncFailure = null) }
        viewModelScope.launch {
            val result = google.signIn(host)
            activity.update { it.copy(signIn = result) }
            if (result == SignInResult.SignedIn) syncNow()
        }
    }

    fun signOut() {
        activity.update { it.copy(signIn = null, syncFailure = null) }
        viewModelScope.launch { auth.signOut() }
    }

    fun syncNow() {
        if (activity.value.isSyncing) return
        activity.update { it.copy(isSyncing = true, syncFailure = null) }
        viewModelScope.launch {
            val result = syncService.sync()
            activity.update { it.copy(isSyncing = false, syncFailure = (result as? SyncResult.Failed)?.reason) }
        }
    }

    /** Asks for the screen lock first, so nobody holding an open phone can switch it either way. */
    fun setAppLock(host: FragmentActivity, title: String, enabled: Boolean) {
        activity.update { it.copy(lockProblem = null) }
        lock.authenticate(host, title) { result ->
            when (result) {
                UnlockResult.Success -> viewModelScope.launch { lock.setEnabled(enabled) }
                UnlockResult.Cancelled -> Unit
                is UnlockResult.Failed -> activity.update { it.copy(lockProblem = result.message) }
            }
        }
    }

    fun deleteAllData() = delete {
        onWiped(wipe.wipe(), R.string.settings_deleted)
    }

    fun deleteAccount() = delete {
        when (val result = accountDeletion.deleteAccount()) {
            is ApiResult.Success -> onWiped(result.value, R.string.settings_account_deleted)
            is ApiResult.Failure -> activity.update { it.copy(accountFailure = result.reason) }
        }
    }

    private fun delete(action: suspend () -> Unit) {
        if (activity.value.isDeleting) return
        activity.update { it.copy(isDeleting = true, isWipeIncomplete = false, accountFailure = null) }
        // In the app's scope, so leaving the screen cannot stop it half way.
        appScope.launch {
            action()
            activity.update { it.copy(isDeleting = false) }
        }
    }

    private fun onWiped(failed: Set<WipeStep>, @StringRes confirmation: Int) {
        if (failed.isEmpty()) messages.show(UserMessage { it.getString(confirmation) })
        else activity.update { it.copy(isWipeIncomplete = true) }
    }
}
