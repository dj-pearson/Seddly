package com.pearsonmedia.seddly.service.security

import android.content.Context
import android.os.SystemClock
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricManager.Authenticators.BIOMETRIC_WEAK
import androidx.biometric.BiometricManager.Authenticators.DEVICE_CREDENTIAL
import androidx.biometric.BiometricPrompt
import androidx.core.content.ContextCompat
import androidx.fragment.app.FragmentActivity
import com.pearsonmedia.seddly.R
import com.pearsonmedia.seddly.data.settings.AppSettings
import dagger.hilt.android.qualifiers.ApplicationContext
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import javax.inject.Inject
import javax.inject.Singleton

sealed interface UnlockResult {
    data object Success : UnlockResult

    /** The person closed the question. Nothing to explain. */
    data object Cancelled : UnlockResult
    data class Failed(val message: String) : UnlockResult
}

/**
 * Asks for a fingerprint, a face or the phone's own PIN, pattern or password
 * before showing anything. Every process starts locked.
 */
@Singleton
class AppLock(private val settings: AppSettings, private val canAuthenticate: () -> Boolean, private val clock: () -> Long) {

    @Inject
    constructor(@ApplicationContext context: Context, settings: AppSettings) : this(
        settings,
        { BiometricManager.from(context).canAuthenticate(AUTHENTICATORS) == BiometricManager.BIOMETRIC_SUCCESS },
        SystemClock::elapsedRealtime
    )

    private val unlocked = MutableStateFlow(false)
    private var hiddenAt: Long? = null

    val isEnabled: Flow<Boolean> = settings.snapshot.map { it.appLockEnabled }.distinctUntilChanged()
    val isLocked: Flow<Boolean> = combine(isEnabled, unlocked) { enabled, open -> enabled && !open }.distinctUntilChanged()

    /** False when the phone has neither a screen lock nor a usable biometric. */
    fun isAvailable(): Boolean = canAuthenticate()

    fun onHidden() {
        hiddenAt = clock()
    }

    /** Picking a photo or answering a permission question also hides the app, so a short absence is not a new visit. */
    fun onShown() {
        val since = hiddenAt ?: return
        hiddenAt = null
        if (clock() - since >= GRACE_MS) unlocked.value = false
    }

    fun onUnlocked() {
        unlocked.value = true
    }

    /** Call only after [authenticate] succeeded, both to turn it on and to turn it off. */
    suspend fun setEnabled(enabled: Boolean) {
        unlocked.value = true
        settings.setAppLockEnabled(enabled)
    }

    fun authenticate(activity: FragmentActivity, title: String, onResult: (UnlockResult) -> Unit) {
        val prompt = BiometricPrompt(
            activity, ContextCompat.getMainExecutor(activity),
            object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult) = onResult(UnlockResult.Success)

                override fun onAuthenticationError(errorCode: Int, errString: CharSequence) = onResult(
                    when (errorCode) {
                        BiometricPrompt.ERROR_USER_CANCELED, BiometricPrompt.ERROR_NEGATIVE_BUTTON, BiometricPrompt.ERROR_CANCELED ->
                            UnlockResult.Cancelled
                        else -> UnlockResult.Failed(errString.toString().ifBlank { activity.getString(R.string.lock_failed) })
                    }
                )
            }
        )
        prompt.authenticate(BiometricPrompt.PromptInfo.Builder().setTitle(title).setAllowedAuthenticators(AUTHENTICATORS).build())
    }

    companion object {
        const val GRACE_MS = 30_000L

        // The only pair with a device credential that every supported version accepts.
        private const val AUTHENTICATORS = BIOMETRIC_WEAK or DEVICE_CREDENTIAL
    }
}
