package com.pearsonmedia.seddly.ui

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.provider.Settings
import androidx.core.net.toUri

object AppLinks {
    const val TERMS = "https://seddly.com/terms"
    const val PRIVACY = "https://seddly.com/privacy"
    const val SUPPORT = "https://seddly.com/support"
    const val SUBSCRIPTIONS = "https://play.google.com/store/account/subscriptions"
}

/** False when no app on the device can open the link. */
fun Context.openLink(url: String): Boolean = startSafely(Intent(Intent.ACTION_VIEW, url.toUri()))

fun Context.openAppSettings(): Boolean =
    startSafely(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, "package:$packageName".toUri()))

fun Context.openNotificationSettings(): Boolean =
    startSafely(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, packageName))

/** False when no app on the device can handle [intent]. */
fun Context.startSafely(intent: Intent): Boolean = try {
    startActivity(intent)
    true
} catch (_: ActivityNotFoundException) {
    false
}
