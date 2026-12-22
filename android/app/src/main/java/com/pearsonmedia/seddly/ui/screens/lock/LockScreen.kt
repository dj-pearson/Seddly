package com.pearsonmedia.seddly.ui.screens.lock

import android.content.Intent
import android.provider.Settings
import androidx.activity.compose.LocalActivity
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.fragment.app.FragmentActivity
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.withResumed
import com.pearsonmedia.seddly.R
import com.pearsonmedia.seddly.service.security.AppLock
import com.pearsonmedia.seddly.service.security.UnlockResult
import com.pearsonmedia.seddly.ui.components.PrimaryButton
import com.pearsonmedia.seddly.ui.startSafely
import com.pearsonmedia.seddly.ui.theme.SeddlyTheme

@Composable
fun LockScreen(lock: AppLock) {
    val activity = LocalActivity.current as? FragmentActivity ?: return
    val context = LocalContext.current
    val title = stringResource(R.string.lock_unlock)
    var isAvailable by remember { mutableStateOf(lock.isAvailable()) }
    var problem by remember { mutableStateOf<String?>(null) }
    val unlock = {
        problem = null
        lock.authenticate(activity, title) { result ->
            when (result) {
                UnlockResult.Success -> lock.onUnlocked()
                UnlockResult.Cancelled -> Unit
                is UnlockResult.Failed -> problem = result.message
            }
        }
    }
    // The person may come back from adding a screen lock.
    LifecycleResumeEffect(Unit) {
        isAvailable = lock.isAvailable()
        onPauseOrDispose {}
    }
    // Asks once by itself. After a cancel only the button asks again, or it could never be left.
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    LaunchedEffect(isAvailable) { if (isAvailable) lifecycle.withResumed { unlock() } }
    LockContent(isAvailable, problem, onUnlock = unlock, onAddScreenLock = { context.startSafely(Intent(Settings.ACTION_SECURITY_SETTINGS)) })
}

@Composable
internal fun LockContent(isAvailable: Boolean, problem: String?, onUnlock: () -> Unit, onAddScreenLock: () -> Unit) {
    Box(Modifier.fillMaxSize().safeDrawingPadding(), contentAlignment = Alignment.Center) {
        Column(
            Modifier.verticalScroll(rememberScrollState()).widthIn(max = 420.dp).padding(32.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(16.dp)
        ) {
            Icon(painterResource(R.drawable.ic_mark), contentDescription = null, tint = SeddlyTheme.colors.accentText, modifier = Modifier.size(56.dp))
            Text(
                stringResource(R.string.lock_title),
                style = MaterialTheme.typography.headlineSmall,
                textAlign = TextAlign.Center,
                modifier = Modifier.semantics { heading() }
            )
            val message = if (isAvailable) problem else stringResource(R.string.lock_no_screen_lock)
            if (message != null) {
                Text(
                    message, textAlign = TextAlign.Center, color = SeddlyTheme.colors.muted,
                    modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite }
                )
            }
            if (isAvailable) PrimaryButton(stringResource(R.string.lock_unlock_button), onUnlock)
            else PrimaryButton(stringResource(R.string.lock_add_screen_lock), onAddScreenLock)
        }
    }
}
