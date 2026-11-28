package com.flowmode.flow_mode.focus

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/**
 * Handles Start, Pause, Resume, and Stop intents triggered from the home-screen
 * widget or ongoing notification even when the Flutter engine is terminated.
 */
class FocusActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        val action = intent?.action ?: return

        when (action) {
            ACTION_START -> {
                val active = FocusSessionStore.getActiveSession(context)
                if (active == null) {
                    val cfg = FocusSessionStore.getWidgetConfig(context)
                    FocusSessionStore.startSession(
                        context = context,
                        sessionId = null,
                        taskId = cfg.selectedTaskId,
                        taskTitle = cfg.selectedTaskTitle,
                        categoryId = cfg.selectedCategoryId,
                        sessionMode = cfg.defaultTimerMode,
                        phase = FocusSessionStore.PHASE_FOCUS,
                        targetDurationSeconds = cfg.defaultTargetSeconds,
                        emitJournalEvent = true,
                    )
                } else if (active.status == FocusSessionStore.STATUS_PAUSED) {
                    FocusSessionStore.resumeSession(context, emitJournalEvent = true)
                }
                FocusTimerService.start(context)
                FocusWidgetProvider.refreshAllWidgets(context)
            }

            ACTION_PAUSE -> {
                val paused = FocusSessionStore.pauseSession(context, emitJournalEvent = true)
                FocusTimerService.stop(context)
                if (paused != null) {
                    FocusNotificationHelper.showPausedNotification(context, paused)
                } else {
                    FocusNotificationHelper.cancelTimerNotification(context)
                }
                FocusWidgetProvider.refreshAllWidgets(context)
            }

            ACTION_RESUME -> {
                val resumed = FocusSessionStore.resumeSession(context, emitJournalEvent = true)
                if (resumed != null && resumed.status == FocusSessionStore.STATUS_RUNNING) {
                    FocusTimerService.start(context)
                }
                FocusWidgetProvider.refreshAllWidgets(context)
            }

            ACTION_STOP -> {
                FocusSessionStore.finishSession(context, emitJournalEvent = true)
                FocusTimerService.stop(context)
                FocusNotificationHelper.cancelTimerNotification(context)
                FocusWidgetProvider.refreshAllWidgets(context)
            }
        }
    }

    companion object {
        const val ACTION_START = "com.flowmode.app.focus.ACTION_START"
        const val ACTION_PAUSE = "com.flowmode.app.focus.ACTION_PAUSE"
        const val ACTION_RESUME = "com.flowmode.app.focus.ACTION_RESUME"
        const val ACTION_STOP = "com.flowmode.app.focus.ACTION_STOP"
    }
}
