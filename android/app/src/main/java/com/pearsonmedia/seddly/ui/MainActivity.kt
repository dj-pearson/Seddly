package com.pearsonmedia.seddly.ui

import android.content.Intent
import android.os.Bundle
import android.view.WindowManager
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Surface
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.Modifier
import androidx.core.splashscreen.SplashScreen.Companion.installSplashScreen
import androidx.fragment.app.FragmentActivity
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.pearsonmedia.seddly.service.security.AppLock
import com.pearsonmedia.seddly.ui.navigation.LaunchTarget
import com.pearsonmedia.seddly.ui.navigation.Messages
import com.pearsonmedia.seddly.ui.navigation.SeddlyNavHost
import com.pearsonmedia.seddly.ui.screens.lock.LockScreen
import com.pearsonmedia.seddly.ui.screens.onboarding.OnboardingScreen
import com.pearsonmedia.seddly.ui.theme.SeddlyTheme
import dagger.hilt.android.AndroidEntryPoint
import javax.inject.Inject

/** A FragmentActivity because the system's unlock prompt needs one. */
@AndroidEntryPoint
class MainActivity : FragmentActivity() {
    @Inject
    lateinit var appLock: AppLock

    private val viewModel: AppViewModel by viewModels()

    override fun onCreate(savedInstanceState: Bundle?) {
        val splash = installSplashScreen()
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        // Nothing may show before it is known whether the app is locked.
        splash.setKeepOnScreenCondition { viewModel.gate.value == null }

        // A recreated activity, or one reopened from Recents, still holds its
        // old intent and must not repeat it.
        val isReplay = savedInstanceState != null || intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0
        if (isReplay) forgetIntent() else open(intent)

        setContent {
            val target by viewModel.launchTarget.collectAsStateWithLifecycle()
            val gate by viewModel.gate.collectAsStateWithLifecycle()
            val isPrivate by viewModel.isLockEnabled.collectAsStateWithLifecycle()
            // Blanks the picture in Recents and blocks screenshots. Dialogs inherit it.
            LaunchedEffect(isPrivate) {
                if (isPrivate) window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                else window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
            }
            SeddlyTheme {
                Surface(modifier = Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
                    val states = rememberSaveableStateHolder()
                    when (gate) {
                        null -> Unit
                        Gate.LOCKED -> LockScreen(appLock)
                        Gate.ONBOARDING -> {
                            val snackbar = remember { SnackbarHostState() }
                            // "Delete all data" ends up here, and its confirmation with it.
                            Messages(viewModel, snackbar)
                            OnboardingScreen(snackbar, onDone = viewModel::onOnboardingDone)
                        }
                        // Removed while locked, not covered, so that no dialog stays on top.
                        Gate.OPEN -> states.SaveableStateProvider("app") {
                            SeddlyNavHost(launchTarget = target, onLaunchTargetHandled = viewModel::onTargetHandled, viewModel = viewModel)
                        }
                    }
                }
            }
        }
    }

    override fun onStart() {
        super.onStart()
        appLock.onShown()
    }

    override fun onStop() {
        super.onStop()
        if (!isChangingConfigurations) appLock.onHidden()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        open(intent)
    }

    private fun open(intent: Intent) {
        LaunchTarget.from(intent, packageName)?.let(viewModel::openTarget)
        forgetIntent()
    }

    /**
     * The navigation library follows certain extras in the activity's intent to
     * any screen, with any arguments. It must not see them: any app can send
     * them, and only [LaunchTarget] knows what is allowed.
     */
    private fun forgetIntent() {
        val bare = Intent(intent.action).setComponent(componentName)
        intent.categories?.forEach(bare::addCategory)
        intent = bare
    }
}
