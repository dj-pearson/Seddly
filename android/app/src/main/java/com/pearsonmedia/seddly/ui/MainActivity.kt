package com.pearsonmedia.seddly.ui

import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.pearsonmedia.seddly.ui.navigation.LaunchTarget
import com.pearsonmedia.seddly.ui.navigation.SeddlyNavHost
import com.pearsonmedia.seddly.ui.theme.SeddlyTheme
import dagger.hilt.android.AndroidEntryPoint
import kotlinx.coroutines.flow.MutableStateFlow

@AndroidEntryPoint
class MainActivity : ComponentActivity() {

    /** Set by an intent and cleared once the app has gone there. */
    private val pendingTarget = MutableStateFlow<LaunchTarget?>(null)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()

        // A recreated activity, or one reopened from Recents, still holds its
        // old intent and must not repeat it.
        val isReplay = savedInstanceState != null || intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0
        if (!isReplay) pendingTarget.value = LaunchTarget.from(intent, packageName)

        setContent {
            val target by pendingTarget.collectAsStateWithLifecycle()
            SeddlyTheme {
                Surface(modifier = Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
                    SeddlyNavHost(launchTarget = target, onLaunchTargetHandled = { pendingTarget.value = null })
                }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        LaunchTarget.from(intent, packageName)?.let { pendingTarget.value = it }
    }
}
