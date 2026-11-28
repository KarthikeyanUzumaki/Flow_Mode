package com.flowmode.flow_mode.focus

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.SystemClock
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import com.flowmode.flow_mode.MainActivity
import com.flowmode.flow_mode.R
import kotlin.math.max

/**
 * Shared notification builder for ongoing focus FGS notifications, paused
 * standard notifications, post-reboot recovery prompts, and Pomodoro completion.
 */
object FocusNotificationHelper {
    const val CHANNEL_TIMER_ID = "flow_mode_focus_timer"
    const val CHANNEL_ALERT_ID = "flow_mode_focus_alerts"
    const val TIMER_NOTIFICATION_ID = 5001
    const val PHASE_COMPLETE_NOTIFICATION_ID = 5002

    const val EXTRA_ROUTE = "flow_route"
    const val ROUTE_FOCUS = "/focus"

    fun ensureChannels(context: Context) {
        val manager = context.getSystemService(NotificationManager::class.java) ?: return
        if (manager.getNotificationChannel(CHANNEL_TIMER_ID) == null) {
            manager.createNotificationChannel(
                NotificationChannel(
                    CHANNEL_TIMER_ID,
                    "Focus Timer",
                    NotificationManager.IMPORTANCE_LOW,
                ).apply {
                    description = "Ongoing timer status and controls while focusing."
                    setShowBadge(false)
                },
            )
        }
        if (manager.getNotificationChannel(CHANNEL_ALERT_ID) == null) {
            manager.createNotificationChannel(
                NotificationChannel(
                    CHANNEL_ALERT_ID,
                    "Focus Session Alerts",
                    NotificationManager.IMPORTANCE_HIGH,
                ).apply {
                    description = "Alerts when a Pomodoro focus or break phase finishes."
                },
            )
        }
    }

    fun buildRunningNotification(
        context: Context,
        session: FocusSessionStore.ActiveSession,
    ): Notification {
        ensureChannels(context)
        val nowElapsed = SystemClock.elapsedRealtime()
        val focusedMs = session.computeFocusedMs(nowElapsed)
        val isCountdown = session.targetDurationSeconds != null
        val targetMs = (session.targetDurationSeconds ?: 0) * 1000L

        // Notification.Builder.setWhen requires UTC wall-clock ms, whereas Chronometer
        // in RemoteViews uses elapsedRealtime().
        val nowWall = System.currentTimeMillis()
        val notificationWhenUtc = if (isCountdown) {
            val remainingMs = max(0L, targetMs - focusedMs)
            nowWall + remainingMs
        } else {
            nowWall - focusedMs
        }

        val taskLabel = session.taskTitle ?: if (session.phase == FocusSessionStore.PHASE_BREAK) "Break time" else "Deep Focus"
        val modeLabel = formatModePhaseLabel(session.sessionMode, session.phase)

        val pauseIntent = actionPendingIntent(context, FocusActionReceiver.ACTION_PAUSE, 5101)
        val stopIntent = actionPendingIntent(context, FocusActionReceiver.ACTION_STOP, 5102)

        return NotificationCompat.Builder(context, CHANNEL_TIMER_ID)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(taskLabel)
            .setContentText("$modeLabel · Focusing")
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setUsesChronometer(true)
            .setChronometerCountDown(isCountdown)
            .setWhen(notificationWhenUtc)
            .setShowWhen(true)
            .setCategory(NotificationCompat.CATEGORY_PROGRESS)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setContentIntent(launchFocusPendingIntent(context))
            .addAction(0, "Pause", pauseIntent)
            .addAction(0, "Finish", stopIntent)
            .build()
    }

    fun showPausedNotification(
        context: Context,
        session: FocusSessionStore.ActiveSession,
    ) {
        if (!canPostNotifications(context)) return
        ensureChannels(context)

        val elapsedSec = session.computeFocusedSeconds(SystemClock.elapsedRealtime())
        val displayTime = if (session.targetDurationSeconds != null) {
            FocusSessionStore.formatDuration(max(0, session.targetDurationSeconds - elapsedSec))
        } else {
            FocusSessionStore.formatDuration(elapsedSec)
        }
        val title = session.taskTitle ?: "Focus paused"
        val content = if (session.interruptedByReboot) {
            "Session paused after device restart ($displayTime) · Resume or Finish"
        } else {
            "${formatModePhaseLabel(session.sessionMode, session.phase)} paused at $displayTime"
        }

        val resumeIntent = actionPendingIntent(context, FocusActionReceiver.ACTION_RESUME, 5103)
        val stopIntent = actionPendingIntent(context, FocusActionReceiver.ACTION_STOP, 5104)

        val notification = NotificationCompat.Builder(context, CHANNEL_TIMER_ID)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(title)
            .setContentText(content)
            .setOngoing(false)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .setCategory(NotificationCompat.CATEGORY_STATUS)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setContentIntent(launchFocusPendingIntent(context))
            .addAction(0, "Resume", resumeIntent)
            .addAction(0, "Finish", stopIntent)
            .build()

        try {
            NotificationManagerCompat.from(context).notify(TIMER_NOTIFICATION_ID, notification)
        } catch (_: SecurityException) {
            // POST_NOTIFICATIONS denied gracefully.
        }
    }

    fun showPhaseCompleteNotification(
        context: Context,
        taskTitle: String?,
        phase: String,
    ) {
        if (!canPostNotifications(context)) return
        ensureChannels(context)

        val title = if (phase == FocusSessionStore.PHASE_BREAK) {
            "Break complete"
        } else {
            "Focus session complete"
        }
        val body = if (taskTitle != null) {
            "$taskTitle · Tap to continue"
        } else {
            "Ready for your next block"
        }

        val notification = NotificationCompat.Builder(context, CHANNEL_ALERT_ID)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(title)
            .setContentText(body)
            .setAutoCancel(true)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setCategory(NotificationCompat.CATEGORY_ALARM)
            .setContentIntent(launchFocusPendingIntent(context))
            .build()

        try {
            NotificationManagerCompat.from(context)
                .notify(PHASE_COMPLETE_NOTIFICATION_ID, notification)
        } catch (_: SecurityException) {
            // Ignored cleanly when notifications disabled.
        }
    }

    fun cancelTimerNotification(context: Context) {
        NotificationManagerCompat.from(context).cancel(TIMER_NOTIFICATION_ID)
    }

    fun canPostNotifications(context: Context): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            return ContextCompat.checkSelfPermission(
                context,
                android.Manifest.permission.POST_NOTIFICATIONS,
            ) == PackageManager.PERMISSION_GRANTED
        }
        return NotificationManagerCompat.from(context).areNotificationsEnabled()
    }

    fun launchFocusPendingIntent(context: Context): PendingIntent {
        val intent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra(EXTRA_ROUTE, ROUTE_FOCUS)
        }
        return PendingIntent.getActivity(
            context,
            5100,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    private fun actionPendingIntent(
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

    private fun formatModePhaseLabel(mode: String, phase: String): String {
        if (phase == FocusSessionStore.PHASE_BREAK) return "Break"
        return when (mode) {
            FocusSessionStore.MODE_POMODORO_25 -> "Pomodoro 25/5"
            FocusSessionStore.MODE_POMODORO_50 -> "Pomodoro 50/10"
            FocusSessionStore.MODE_POMODORO_CUSTOM -> "Custom Pomodoro"
            else -> "Stopwatch"
        }
    }
}
