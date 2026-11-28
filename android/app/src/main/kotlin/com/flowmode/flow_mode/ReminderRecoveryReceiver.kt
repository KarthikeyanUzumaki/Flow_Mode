package com.flowmode.flow_mode

import android.app.AlarmManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.util.Log
import com.dexterous.flutterlocalnotifications.ScheduledNotificationBootReceiver
import org.json.JSONArray

/**
 * Recovers scheduled task reminders across device reboots, package updates, and
 * Android 12+ exact-alarm permission state changes.
 *
 * `flutter_local_notifications` drops cached exact alarms from SharedPreferences
 * when [AlarmManager.canScheduleExactAlarms] is false during reschedule. Before
 * delegating to [ScheduledNotificationBootReceiver], this receiver reconciles
 * the cached `scheduleMode` to `exactAllowWhileIdle` or `inexactAllowWhileIdle`
 * so revoking exact alarms gracefully falls back without losing reminders, and
 * granting exact alarms upgrades existing reminders cleanly.
 */
class ReminderRecoveryReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        val action = intent?.action ?: return
        val isSupportedAction =
            action == Intent.ACTION_BOOT_COMPLETED ||
                action == Intent.ACTION_MY_PACKAGE_REPLACED ||
                action == QUICKBOOT_POWERON ||
                action == HTC_QUICKBOOT_POWERON ||
                action == AlarmManager.ACTION_SCHEDULE_EXACT_ALARM_PERMISSION_STATE_CHANGED

        if (!isSupportedAction) {
            return
        }

        val canExact = canScheduleExact(context)
        val cachedCount = reconcileCachedScheduleModes(context, canExact)
        Log.i(
            TAG,
            "Received $action (canExact=$canExact, cachedReminders=$cachedCount). Rescheduling reminders.",
        )

        val delegateIntent =
            if (action == AlarmManager.ACTION_SCHEDULE_EXACT_ALARM_PERMISSION_STATE_CHANGED) {
                Intent(Intent.ACTION_BOOT_COMPLETED)
            } else {
                intent
            }

        try {
            ScheduledNotificationBootReceiver().onReceive(context, delegateIntent)
        } catch (e: Exception) {
            Log.e(TAG, "Failed to reschedule reminders for $action", e)
        }
    }

    private fun canScheduleExact(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) {
            return true
        }
        val alarmManager =
            context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return false
        return alarmManager.canScheduleExactAlarms()
    }

    private fun reconcileCachedScheduleModes(
        context: Context,
        canExact: Boolean,
    ): Int {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val rawJson = prefs.getString(PREFS_NAME, null) ?: return 0
        val targetMode = if (canExact) MODE_EXACT_IDLE else MODE_INEXACT_IDLE

        return try {
            val array = JSONArray(rawJson)
            var changed = false
            for (i in 0 until array.length()) {
                val item = array.optJSONObject(i) ?: continue
                if (item.optString(KEY_SCHEDULE_MODE) != targetMode) {
                    item.put(KEY_SCHEDULE_MODE, targetMode)
                    changed = true
                }
            }
            if (changed) {
                prefs.edit().putString(PREFS_NAME, array.toString()).commit()
            }
            array.length()
        } catch (e: Exception) {
            Log.e(TAG, "Unable to reconcile cached schedule modes", e)
            0
        }
    }

    private companion object {
        const val TAG = "FlowModeReminderRecovery"
        const val PREFS_NAME = "scheduled_notifications"
        const val KEY_SCHEDULE_MODE = "scheduleMode"
        const val MODE_EXACT_IDLE = "exactAllowWhileIdle"
        const val MODE_INEXACT_IDLE = "inexactAllowWhileIdle"
        const val QUICKBOOT_POWERON = "android.intent.action.QUICKBOOT_POWERON"
        const val HTC_QUICKBOOT_POWERON = "com.htc.intent.action.QUICKBOOT_POWERON"
    }
}
