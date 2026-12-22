package com.pearsonmedia.seddly.ui

import android.os.Build
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.pearsonmedia.seddly.R
import com.pearsonmedia.seddly.data.repository.CommitmentRepository
import com.pearsonmedia.seddly.data.settings.AppSettings
import com.pearsonmedia.seddly.service.notification.NotificationService
import com.pearsonmedia.seddly.service.security.AppLock
import com.pearsonmedia.seddly.ui.navigation.LaunchTarget
import dagger.hilt.android.lifecycle.HiltViewModel
import javax.inject.Inject
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch

/** What stands between the user and the ledger. */
enum class Gate { LOCKED, ONBOARDING, OPEN }

/** Decisions made on behalf of every screen. */
@HiltViewModel
class AppViewModel @Inject constructor(
    private val repository: CommitmentRepository,
    private val settings: AppSettings,
    private val notifications: NotificationService,
    lock: AppLock,
    private val userMessages: UserMessages
) : ViewModel() {

    /** Set by an intent and cleared once the app has gone there. Kept here, so it outlives a turned phone and the lock. */
    private val _launchTarget = MutableStateFlow<LaunchTarget?>(null)
    val launchTarget: StateFlow<LaunchTarget?> = _launchTarget.asStateFlow()

    fun openTarget(target: LaunchTarget) {
        _launchTarget.value = target
    }

    fun onTargetHandled() {
        _launchTarget.value = null
    }

    val messages: Flow<UserMessage> = userMessages.messages

    /** Null until the settings have been read. */
    val gate: StateFlow<Gate?> = combine(settings.snapshot, lock.isLocked) { current, locked ->
        when {
            locked -> Gate.LOCKED
            !current.onboardingCompleted -> Gate.ONBOARDING
            else -> Gate.OPEN
        }
    }.stateIn(viewModelScope, SharingStarted.Eagerly, null)

    val isLockEnabled: StateFlow<Boolean> = lock.isEnabled.stateIn(viewModelScope, SharingStarted.Eagerly, false)

    fun show(message: UserMessage) = userMessages.show(message)

    fun onOnboardingDone() {
        viewModelScope.launch { settings.setOnboardingCompleted() }
    }

    /** Outlives the snackbar that offered it. */
    fun undo(message: UserMessage) {
        viewModelScope.launch {
            if (message.undo?.invoke() == false) userMessages.show(UserMessage { it.getString(R.string.undo_too_late) })
        }
    }

    private val _showReminderPrompt = MutableStateFlow(false)
    val showReminderPrompt: StateFlow<Boolean> = _showReminderPrompt.asStateFlow()

    /** Full id for a link, or null when this device does not have the commitment. */
    suspend fun resolveCommitment(idOrPrefix: String): String? = repository.resolveId(idOrPrefix)

    /**
     * A deadline was just saved, which is when a reminder makes sense. Asks
     * once; after that Settings shows the way.
     */
    fun onDeadlineSaved() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU || notifications.canNotify()) return
        viewModelScope.launch {
            val current = settings.current()
            if (current.remindersEnabled && !current.notificationPermissionAsked) _showReminderPrompt.value = true
        }
    }

    fun onReminderPromptAnswered() {
        _showReminderPrompt.value = false
        viewModelScope.launch { settings.setNotificationPermissionAsked() }
    }
}
