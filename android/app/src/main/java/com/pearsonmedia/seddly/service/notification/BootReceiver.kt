package com.pearsonmedia.seddly.service.notification

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import com.pearsonmedia.seddly.service.MaintenanceWorker

/** Alarms are lost on reboot and update, and wrong after a clock or time-zone change. */
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action in ACTIONS) MaintenanceWorker.runNow(context)
    }

    private companion object {
        val ACTIONS = setOf(
            Intent.ACTION_BOOT_COMPLETED,
            Intent.ACTION_MY_PACKAGE_REPLACED,
            Intent.ACTION_TIME_CHANGED,
            Intent.ACTION_TIMEZONE_CHANGED
        )
    }
}
