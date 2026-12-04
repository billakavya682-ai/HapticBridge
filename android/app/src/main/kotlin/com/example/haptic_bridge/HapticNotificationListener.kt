package com.example.haptic_bridge

import android.app.Notification
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification

/**
 * Receives Android notifications (only after the user enables Notification
 * Access for HapticBridge) and forwards the title, app and category to Flutter,
 * which converts them into a HapticLang vibration.
 *
 * Notification body text is never read or forwarded.
 */
class HapticNotificationListener : NotificationListenerService() {

    override fun onNotificationPosted(sbn: StatusBarNotification?) {
        if (sbn == null) return
        // Skip our own notifications and ongoing ones (music, downloads...).
        if (sbn.packageName == packageName) return
        if (sbn.isOngoing) return

        val notification = sbn.notification ?: return
        val title = notification.extras
            ?.getCharSequence(Notification.EXTRA_TITLE)
            ?.toString()
            ?: ""
        val category = notification.category ?: ""

        MainActivity.sendNotification(title, sbn.packageName, category)
    }
}
