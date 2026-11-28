package com.flowmode.flow_mode.focus

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.SystemClock
import android.view.View
import android.widget.RemoteViews
import com.flowmode.flow_mode.R
import kotlin.math.max

/**
 * Native Kotlin AppWidgetProvider rendering Flow Mode's Focus card using
 * system-driven [android.widget.Chronometer] (`elapsedRealtime`) without
 * 1-second AppWidgetManager polling.
 */
class FocusWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        val active = FocusSessionStore.recoverIfRebooted(context)
        val config = FocusSessionStore.getWidgetConfig(context)
        for (appWidgetId in appWidgetIds) {
            updateWidget(context, appWidgetManager, appWidgetId, active, config)
        }
    }

    override fun onEnabled(context: Context) {
        super.onEnabled(context)
        refreshAllWidgets(context)
    }

    companion object {
        fun refreshAllWidgets(context: Context) {
            val manager = AppWidgetManager.getInstance(context) ?: return
            val component = ComponentName(context, FocusWidgetProvider::class.java)
            val ids = manager.getAppWidgetIds(component)
            if (ids.isEmpty()) return

            val active = FocusSessionStore.recoverIfRebooted(context)
            val config = FocusSessionStore.getWidgetConfig(context)
            for (id in ids) {
                updateWidget(context, manager, id, active, config)
            }
        }

        private fun updateWidget(
            context: Context,
            manager: AppWidgetManager,
            appWidgetId: Int,
            active: FocusSessionStore.ActiveSession?,
            config: FocusSessionStore.WidgetConfig,
        ) {
            val views = RemoteViews(context.packageName, R.layout.widget_focus)
            val nowElapsed = SystemClock.elapsedRealtime()
            val nowWall = System.currentTimeMillis()
            val baselineTodaySec = config.effectiveTodayBaselineSeconds(nowWall)

            // Clicking the card opens Flow Mode straight into /focus.
            views.setOnClickPendingIntent(
                R.id.widget_root,
                FocusNotificationHelper.launchFocusPendingIntent(context),
            )

            if (active == null) {
                val selectedTitle = config.selectedTaskTitle ?: "Deep Focus"
                val todayLabel = "Today: ${FocusSessionStore.formatCompactTotal(baselineTodaySec)}"
                val defaultPreview = if (config.defaultTargetSeconds != null) {
                    FocusSessionStore.formatDuration(config.defaultTargetSeconds)
                } else {
                    "00:00"
                }

                views.setTextViewText(R.id.widget_status_badge, modeBadge(config.defaultTimerMode))
                views.setTextViewText(R.id.widget_today_total, todayLabel)
                views.setTextViewText(R.id.widget_task_title, selectedTitle)

                views.setChronometer(R.id.widget_chronometer, nowElapsed, null, false)
                views.setViewVisibility(R.id.widget_chronometer, View.GONE)
                views.setViewVisibility(R.id.widget_frozen_time, View.VISIBLE)
                views.setTextViewText(R.id.widget_frozen_time, defaultPreview)

                views.setViewVisibility(R.id.widget_btn_secondary, View.GONE)
                views.setTextViewText(R.id.widget_btn_primary, "Start Focus")
                views.setOnClickPendingIntent(
                    R.id.widget_btn_primary,
                    broadcastAction(context, FocusActionReceiver.ACTION_START, 5201),
                )
            } else {
                val activeFocusedSec = if (active.phase == FocusSessionStore.PHASE_FOCUS) {
                    active.computeFocusedSeconds(nowElapsed)
                } else {
                    0
                }
                val liveTodayTotal = baselineTodaySec + activeFocusedSec
                val todayLabel = "Today: ${FocusSessionStore.formatCompactTotal(liveTodayTotal)}"
                val taskTitle = active.taskTitle
                    ?: if (active.phase == FocusSessionStore.PHASE_BREAK) "Break time" else "Deep Focus"

                views.setTextViewText(R.id.widget_today_total, todayLabel)
                views.setTextViewText(R.id.widget_task_title, taskTitle)

                if (active.status == FocusSessionStore.STATUS_RUNNING) {
                    val focusedMs = active.computeFocusedMs(nowElapsed)
                    val targetSec = active.targetDurationSeconds
                    val isCountdown = targetSec != null
                    val baseElapsed = if (isCountdown) {
                        val remainingMs = max(0L, targetSec!! * 1000L - focusedMs)
                        nowElapsed + remainingMs
                    } else {
                        nowElapsed - focusedMs
                    }

                    val statusText = if (active.phase == FocusSessionStore.PHASE_BREAK) {
                        "Break · Running"
                    } else {
                        "${modeBadge(active.sessionMode)} · Running"
                    }
                    views.setTextViewText(R.id.widget_status_badge, statusText)
                    views.setViewVisibility(R.id.widget_frozen_time, View.GONE)
                    views.setViewVisibility(R.id.widget_chronometer, View.VISIBLE)
                    views.setChronometerCountDown(R.id.widget_chronometer, isCountdown)
                    views.setChronometer(R.id.widget_chronometer, baseElapsed, null, true)

                    views.setTextViewText(R.id.widget_btn_primary, "Pause")
                    views.setOnClickPendingIntent(
                        R.id.widget_btn_primary,
                        broadcastAction(context, FocusActionReceiver.ACTION_PAUSE, 5202),
                    )
                } else {
                    val elapsedSec = active.computeFocusedSeconds(nowElapsed)
                    val displaySec = if (active.targetDurationSeconds != null) {
                        max(0, active.targetDurationSeconds - elapsedSec)
                    } else {
                        elapsedSec
                    }
                    val statusText = if (active.interruptedByReboot) {
                        "Paused after restart"
                    } else if (active.phase == FocusSessionStore.PHASE_BREAK) {
                        "Break · Paused"
                    } else {
                        "${modeBadge(active.sessionMode)} · Paused"
                    }
                    views.setTextViewText(R.id.widget_status_badge, statusText)
                    views.setChronometer(R.id.widget_chronometer, nowElapsed, null, false)
                    views.setViewVisibility(R.id.widget_chronometer, View.GONE)
                    views.setViewVisibility(R.id.widget_frozen_time, View.VISIBLE)
                    views.setTextViewText(
                        R.id.widget_frozen_time,
                        FocusSessionStore.formatDuration(displaySec),
                    )

                    views.setTextViewText(R.id.widget_btn_primary, "Resume")
                    views.setOnClickPendingIntent(
                        R.id.widget_btn_primary,
                        broadcastAction(context, FocusActionReceiver.ACTION_RESUME, 5203),
                    )
                }

                views.setViewVisibility(R.id.widget_btn_secondary, View.VISIBLE)
                views.setTextViewText(R.id.widget_btn_secondary, "Stop")
                views.setOnClickPendingIntent(
                    R.id.widget_btn_secondary,
                    broadcastAction(context, FocusActionReceiver.ACTION_STOP, 5204),
                )
            }

            manager.updateAppWidget(appWidgetId, views)
        }

        private fun modeBadge(mode: String): String {
            return when (mode) {
                FocusSessionStore.MODE_POMODORO_25 -> "Pomodoro 25/5"
                FocusSessionStore.MODE_POMODORO_50 -> "Pomodoro 50/10"
                FocusSessionStore.MODE_POMODORO_CUSTOM -> "Custom Focus"
                else -> "Flow Focus"
            }
        }

        private fun broadcastAction(
            context: Context,
            action: String,
            requestCode: Int,
        ): PendingIntent {
            val intent = Intent(context, FocusActionReceiver::class.java).apply {
                this.action = action
            }
            return PendingIntent.getBroadcast(
                context,
                requestCode,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        }
    }
}
