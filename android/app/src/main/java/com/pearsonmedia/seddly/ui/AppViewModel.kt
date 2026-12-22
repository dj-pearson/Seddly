package com.pearsonmedia.seddly.ui

import android.os.Build
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.pearsonmedia.seddly.data.repository.CommitmentRepository
import com.pearsonmedia.seddly.data.settings.AppSettings
import com.pearsonmedia.seddly.service.notification.NotificationService
import dagger.hilt.android.lifecycle.HiltViewModel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import javax.inject.Inject

/** Decisions the navigation host makes on behalf of every screen. */
@HiltViewModel
class AppViewModel @Inject constructor(
    private val repository: CommitmentRepository,
    private val settings: AppSettings,
    private val notifications: NotificationService
) : ViewModel() {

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
