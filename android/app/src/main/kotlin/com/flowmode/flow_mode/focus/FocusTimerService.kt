package com.flowmode.flow_mode.focus

import android.app.ForegroundServiceStartNotAllowedException
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat

/**
 * Policy-compliant Android foreground service (`specialUse`) active strictly while
 * a user-initiated focus or Pomodoro session is in `running` state.
 *
 * Uses Android's built-in notification `Chronometer` instead of 1-second loops and
 * writes monotonic + UTC checkpoints every 30 seconds for crash/reboot durability.
 */
class FocusTimerService : Service() {
    private val handler = Handler(Looper.getMainLooper())
    private val checkpointRunnable = object : Runnable {
        override fun run() {
            val active = FocusSessionStore.writeRunningCheckpoint(applicationContext)
            if (active == null || active.status != FocusSessionStore.STATUS_RUNNING) {
                stopForegroundAndSelf()
                return
            }
            checkPomodoroTargetReached(active)
            handler.postDelayed(this, CHECKPOINT_INTERVAL_MS)
        }
    }

    private var targetRunnable: Runnable? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val active = FocusSessionStore.recoverIfRebooted(applicationContext)
        if (active == null || active.status != FocusSessionStore.STATUS_RUNNING) {
            stopForegroundAndSelf()
            return START_NOT_STICKY
        }

        val notification = FocusNotificationHelper.buildRunningNotification(
            applicationContext,
            active,
        )

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            ServiceCompat.startForeground(
                this,
                FocusNotificationHelper.TIMER_NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE,
            )
        } else {
            startForeground(FocusNotificationHelper.TIMER_NOTIFICATION_ID, notification)
        }

        handler.removeCallbacks(checkpointRunnable)
        handler.postDelayed(checkpointRunnable, CHECKPOINT_INTERVAL_MS)
        schedulePomodoroCompletionCheck(active)

        return START_NOT_STICKY
    }

    private fun schedulePomodoroCompletionCheck(active: FocusSessionStore.ActiveSession) {
        targetRunnable?.let { handler.removeCallbacks(it) }
        val targetSeconds = active.targetDurationSeconds ?: return
        val focusedMs = active.computeFocusedMs(SystemClock.elapsedRealtime())
        val remainingMs = (targetSeconds * 1000L - focusedMs).coerceAtLeast(0L)

        val runnable = Runnable {
            val latest = FocusSessionStore.getActiveSession(applicationContext)
            if (latest != null && latest.status == FocusSessionStore.STATUS_RUNNING) {
                checkPomodoroTargetReached(latest)
            }
        }
        targetRunnable = runnable
        handler.postDelayed(runnable, remainingMs + 250L)
    }

    private fun checkPomodoroTargetReached(session: FocusSessionStore.ActiveSession) {
        val targetSeconds = session.targetDurationSeconds ?: return
        val focusedSeconds = session.computeFocusedSeconds(SystemClock.elapsedRealtime())
        if (focusedSeconds >= targetSeconds) {
            val finished = FocusSessionStore.finishSession(
                context = applicationContext,
                emitJournalEvent = true,
                overrideFocusedSeconds = targetSeconds,
            )
            if (finished != null) {
                FocusNotificationHelper.cancelTimerNotification(applicationContext)
                FocusNotificationHelper.showPhaseCompleteNotification(
                    applicationContext,
                    taskTitle = finished.taskTitle,
                    phase = finished.phase,
                )
                FocusWidgetProvider.refreshAllWidgets(applicationContext)
            }
            stopForegroundAndSelf()
        }
    }

    private fun stopForegroundAndSelf() {
        handler.removeCallbacks(checkpointRunnable)
        targetRunnable?.let { handler.removeCallbacks(it) }
        targetRunnable = null
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    override fun onDestroy() {
        handler.removeCallbacks(checkpointRunnable)
        targetRunnable?.let { handler.removeCallbacks(it) }
        targetRunnable = null
        super.onDestroy()
    }

    companion object {
        private const val TAG = "FlowModeFocusService"
        private const val CHECKPOINT_INTERVAL_MS = 30_000L

        fun start(context: Context) {
            val active = FocusSessionStore.getActiveSession(context)
            if (active == null || active.status != FocusSessionStore.STATUS_RUNNING) {
                return
            }
            val intent = Intent(context, FocusTimerService::class.java)
            try {
                ContextCompat.startForegroundService(context, intent)
            } catch (e: Exception) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
                    e is ForegroundServiceStartNotAllowedException
                ) {
                    Log.w(TAG, "FGS start not allowed from background; posting standard notification", e)
                } else {
                    Log.w(TAG, "Unable to start FocusTimerService", e)
                }
            }
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, FocusTimerService::class.java))
        }
    }
}
