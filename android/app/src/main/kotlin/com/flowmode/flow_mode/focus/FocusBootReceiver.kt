package com.flowmode.flow_mode.focus

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/**
 * Recovers interrupted active focus sessions across device reboots, package updates,
 * clock changes, and midnight date rollovers without ever launching a foreground
 * service from `BOOT_COMPLETED` (Android 14+/15+ policy compliance).
 */
class FocusBootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        val action = intent?.action ?: return

        when (action) {
            Intent.ACTION_BOOT_COMPLETED,
            Intent.ACTION_MY_PACKAGE_REPLACED,
            QUICKBOOT_POWERON,
            HTC_QUICKBOOT_POWERON,
            -> {
                val recovered = FocusSessionStore.recoverIfRebooted(context)
                if (recovered != null) {
                    // Never start FGS from BOOT_COMPLETED; show standard paused notification.
                    FocusNotificationHelper.showPausedNotification(context, recovered)
                } else {
                    FocusNotificationHelper.cancelTimerNotification(context)
                }
                FocusWidgetProvider.refreshAllWidgets(context)
            }

            Intent.ACTION_TIME_CHANGED,
            Intent.ACTION_TIMEZONE_CHANGED,
            Intent.ACTION_DATE_CHANGED,
            -> {
                val active = FocusSessionStore.getActiveSession(context)
                if (active != null && active.status == FocusSessionStore.STATUS_RUNNING) {
                    FocusNotificationHelper.showPausedNotificationOrRefreshRunning(context, active)
                }
                FocusWidgetProvider.refreshAllWidgets(context)
            }
        }
    }

    private fun FocusNotificationHelper.showPausedNotificationOrRefreshRunning(
        context: Context,
        active: FocusSessionStore.ActiveSession,
    ) {
        if (active.status == FocusSessionStore.STATUS_RUNNING) {
            // Re-post running notification without starting a new service from background if stopped.
            val manager = android.app.NotificationManager::class.java
            val nm = context.getSystemService(manager)
            nm?.notify(
                FocusNotificationHelper.TIMER_NOTIFICATION_ID,
                buildRunningNotification(context, active),
            )
        } else {
            showPausedNotification(context, active)
        }
    }

    private companion object {
        const val QUICKBOOT_POWERON = "android.intent.action.QUICKBOOT_POWERON"
        const val HTC_QUICKBOOT_POWERON = "com.htc.intent.action.QUICKBOOT_POWERON"
    }
}
