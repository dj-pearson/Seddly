package com.pearsonmedia.seddly.service

import android.os.Build
import android.view.HapticFeedbackConstants
import android.view.View

/** Goes through the view, so the system's touch-feedback setting is respected and no permission is needed. */
object HapticsService {
    /** Selection change, such as a tab switch. */
    fun select(view: View) {
        view.performHapticFeedback(
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) HapticFeedbackConstants.CONFIRM
            else HapticFeedbackConstants.VIRTUAL_KEY
        )
    }
}
