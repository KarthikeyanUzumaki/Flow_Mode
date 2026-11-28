package com.flowmode.flow_mode.focus

import android.content.Context
import android.os.Build
import android.os.SystemClock
import android.provider.Settings
import org.json.JSONArray
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.UUID
import kotlin.math.max

/**
 * Native durable focus timer state & outbox journal stored in `SharedPreferences`.
 *
 * Uses Android's dual-clock reliability strategy:
 * - Same boot: [SystemClock.elapsedRealtime] delta added to accumulated focus ms.
 * - Cross-reboot: `BOOT_COUNT` / monotonic regression detection freezes the running
 *   segment at `[lastKnownElapsedMs, lastKnownWallUtcMs]` and records a `device_reboot`
 *   pause event without ever counting powered-off duration as focus time.
 */
object FocusSessionStore {
    private const val PREFS_NAME = "flow_mode_focus_store"
    private const val KEY_ACTIVE_SESSION = "active_session"
    private const val KEY_WIDGET_CONFIG = "widget_config"
    private const val KEY_JOURNAL_EVENTS = "pending_journal_events"
    private const val KEY_NEXT_SEQ = "next_journal_seq"

    @Volatile
    private var eventListener: ((JSONObject) -> Unit)? = null

    data class ActiveSession(
        val sessionId: String,
        val taskId: String?,
        val taskTitle: String?,
        val categoryId: String?,
        val sessionMode: String,
        val phase: String,
        val targetDurationSeconds: Int?,
        val status: String,
        val bootCount: Int,
        val startedAtWallUtcMs: Long,
        val segmentStartElapsedMs: Long,
        val accumulatedFocusedBeforeSegmentMs: Long,
        val lastKnownElapsedMs: Long,
        val lastKnownWallUtcMs: Long,
        val localDateStarted: String,
        val interruptedByReboot: Boolean,
    ) {
        fun computeFocusedMs(nowElapsedMs: Long): Long {
            return if (status == STATUS_RUNNING) {
                accumulatedFocusedBeforeSegmentMs + max(0L, nowElapsedMs - segmentStartElapsedMs)
            } else {
                accumulatedFocusedBeforeSegmentMs
            }
        }

        fun computeFocusedSeconds(nowElapsedMs: Long): Int {
            return (computeFocusedMs(nowElapsedMs) / 1000L).toInt().coerceAtLeast(0)
        }

        fun computeRemainingSeconds(nowElapsedMs: Long): Int? {
            val target = targetDurationSeconds ?: return null
            val focusedSec = computeFocusedSeconds(nowElapsedMs)
            return max(0, target - focusedSec)
        }

        fun toJson(nowElapsedMs: Long = SystemClock.elapsedRealtime()): JSONObject {
            return JSONObject().apply {
                put("sessionId", sessionId)
                if (taskId != null) put("taskId", taskId) else put("taskId", JSONObject.NULL)
                if (taskTitle != null) put("taskTitle", taskTitle) else put("taskTitle", JSONObject.NULL)
                if (categoryId != null) put("categoryId", categoryId) else put("categoryId", JSONObject.NULL)
                put("sessionMode", sessionMode)
                put("phase", phase)
                if (targetDurationSeconds != null) {
                    put("targetDurationSeconds", targetDurationSeconds)
                } else {
                    put("targetDurationSeconds", JSONObject.NULL)
                }
                put("status", status)
                put("bootCount", bootCount)
                put("startedAtWallUtcMs", startedAtWallUtcMs)
                put("segmentStartElapsedMs", segmentStartElapsedMs)
                put("accumulatedFocusedBeforeSegmentMs", accumulatedFocusedBeforeSegmentMs)
                put("lastKnownElapsedMs", lastKnownElapsedMs)
                put("lastKnownWallUtcMs", lastKnownWallUtcMs)
                put("localDateStarted", localDateStarted)
                put("interruptedByReboot", interruptedByReboot)
                put("computedFocusedMs", computeFocusedMs(nowElapsedMs))
            }
        }

        companion object {
            fun fromJson(obj: JSONObject): ActiveSession {
                return ActiveSession(
                    sessionId = obj.getString("sessionId"),
                    taskId = obj.optStringOrNull("taskId"),
                    taskTitle = obj.optStringOrNull("taskTitle"),
                    categoryId = obj.optStringOrNull("categoryId"),
                    sessionMode = obj.optString("sessionMode", MODE_STOPWATCH),
                    phase = obj.optString("phase", PHASE_FOCUS),
                    targetDurationSeconds = if (obj.isNull("targetDurationSeconds")) null else obj.optInt("targetDurationSeconds"),
                    status = obj.optString("status", STATUS_PAUSED),
                    bootCount = obj.optInt("bootCount", -1),
                    startedAtWallUtcMs = obj.getLong("startedAtWallUtcMs"),
                    segmentStartElapsedMs = obj.getLong("segmentStartElapsedMs"),
                    accumulatedFocusedBeforeSegmentMs = obj.optLong("accumulatedFocusedBeforeSegmentMs", 0L),
                    lastKnownElapsedMs = obj.optLong("lastKnownElapsedMs", 0L),
                    lastKnownWallUtcMs = obj.optLong("lastKnownWallUtcMs", 0L),
                    localDateStarted = obj.optString("localDateStarted", formatLocalDateKey(System.currentTimeMillis())),
                    interruptedByReboot = obj.optBoolean("interruptedByReboot", false),
                )
            }
        }
    }

    data class WidgetConfig(
        val selectedTaskId: String?,
        val selectedTaskTitle: String?,
        val selectedCategoryId: String?,
        val todayCompletedFocusSeconds: Int,
        val todayDateKey: String,
        val defaultTimerMode: String,
        val defaultTargetSeconds: Int?,
    ) {
        fun effectiveTodayBaselineSeconds(nowUtcMs: Long): Int {
            val today = formatLocalDateKey(nowUtcMs)
            return if (todayDateKey == today) todayCompletedFocusSeconds else 0
        }

        fun toJson(): JSONObject {
            return JSONObject().apply {
                if (selectedTaskId != null) put("selectedTaskId", selectedTaskId) else put("selectedTaskId", JSONObject.NULL)
                if (selectedTaskTitle != null) put("selectedTaskTitle", selectedTaskTitle) else put("selectedTaskTitle", JSONObject.NULL)
                if (selectedCategoryId != null) put("selectedCategoryId", selectedCategoryId) else put("selectedCategoryId", JSONObject.NULL)
                put("todayCompletedFocusSeconds", todayCompletedFocusSeconds)
                put("todayDateKey", todayDateKey)
                put("defaultTimerMode", defaultTimerMode)
                if (defaultTargetSeconds != null) {
                    put("defaultTargetSeconds", defaultTargetSeconds)
                } else {
                    put("defaultTargetSeconds", JSONObject.NULL)
                }
            }
        }

        companion object {
            fun default(nowUtcMs: Long = System.currentTimeMillis()): WidgetConfig = WidgetConfig(
                selectedTaskId = null,
                selectedTaskTitle = null,
                selectedCategoryId = null,
                todayCompletedFocusSeconds = 0,
                todayDateKey = formatLocalDateKey(nowUtcMs),
                defaultTimerMode = MODE_STOPWATCH,
                defaultTargetSeconds = null,
            )

            fun fromJson(obj: JSONObject?): WidgetConfig {
                if (obj == null) return default()
                return WidgetConfig(
                    selectedTaskId = obj.optStringOrNull("selectedTaskId"),
                    selectedTaskTitle = obj.optStringOrNull("selectedTaskTitle"),
                    selectedCategoryId = obj.optStringOrNull("selectedCategoryId"),
                    todayCompletedFocusSeconds = obj.optInt("todayCompletedFocusSeconds", 0),
                    todayDateKey = obj.optString("todayDateKey", formatLocalDateKey(System.currentTimeMillis())),
                    defaultTimerMode = obj.optString("defaultTimerMode", MODE_STOPWATCH),
                    defaultTargetSeconds = if (obj.isNull("defaultTargetSeconds")) null else obj.optInt("defaultTargetSeconds"),
                )
            }
        }
    }

    fun setEventListener(listener: ((JSONObject) -> Unit)?) {
        eventListener = listener
    }

    fun getCurrentBootCount(context: Context): Int {
        return try {
            Settings.Global.getInt(context.contentResolver, Settings.Global.BOOT_COUNT, -1)
        } catch (_: Exception) {
            -1
        }
    }

    @Synchronized
    fun getWidgetConfig(context: Context): WidgetConfig {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val raw = prefs.getString(KEY_WIDGET_CONFIG, null) ?: return WidgetConfig.default()
        return try {
            WidgetConfig.fromJson(JSONObject(raw))
        } catch (_: Exception) {
            WidgetConfig.default()
        }
    }

    @Synchronized
    fun updateWidgetConfig(context: Context, config: WidgetConfig) {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        prefs.edit().putString(KEY_WIDGET_CONFIG, config.toJson().toString()).commit()
    }

    @Synchronized
    fun getActiveSession(context: Context): ActiveSession? {
        return loadActiveSession(context)
    }

    /**
     * Checks boot identity & elapsed clock sanity. If a reboot occurred, recovers
     * interrupted `running` sessions by freezing focus at `[lastKnownElapsedMs, lastKnownWallUtcMs]`
     * and emitting a `reboot_pause` journal event.
     */
    @Synchronized
    fun recoverIfRebooted(context: Context): ActiveSession? {
        val session = loadActiveSession(context) ?: return null
        val curBoot = getCurrentBootCount(context)
        val curElapsed = SystemClock.elapsedRealtime()

        val bootMismatch =
            (curBoot >= 0 && session.bootCount >= 0 && curBoot != session.bootCount) ||
                curElapsed < session.lastKnownElapsedMs

        if (!bootMismatch) {
            return session
        }

        if (session.status == STATUS_RUNNING) {
            val checkpointDeltaMs = max(0L, session.lastKnownElapsedMs - session.segmentStartElapsedMs)
            val frozenAccumulatedMs = session.accumulatedFocusedBeforeSegmentMs + checkpointDeltaMs
            val pauseWallMs = session.lastKnownWallUtcMs

            val recovered = session.copy(
                status = STATUS_PAUSED,
                bootCount = curBoot,
                segmentStartElapsedMs = curElapsed,
                accumulatedFocusedBeforeSegmentMs = frozenAccumulatedMs,
                lastKnownElapsedMs = curElapsed,
                lastKnownWallUtcMs = System.currentTimeMillis(),
                interruptedByReboot = true,
            )
            saveActiveSession(context, recovered)
            appendJournalEvent(
                context = context,
                type = EVENT_REBOOT_PAUSE,
                session = recovered,
                wallUtcMs = pauseWallMs,
                elapsedMs = session.lastKnownElapsedMs,
                bootCount = session.bootCount,
                focusedDurationSeconds = (frozenAccumulatedMs / 1000L).toInt().coerceAtLeast(0),
                reason = REASON_DEVICE_REBOOT,
            )
            return recovered
        }

        // Already paused across reboot: preserve accumulated focus and rebase boot/elapsed baseline.
        val updatedPaused = session.copy(
            bootCount = curBoot,
            segmentStartElapsedMs = curElapsed,
            lastKnownElapsedMs = curElapsed,
            lastKnownWallUtcMs = System.currentTimeMillis(),
        )
        saveActiveSession(context, updatedPaused)
        return updatedPaused
    }

    @Synchronized
    fun startSession(
        context: Context,
        sessionId: String?,
        taskId: String?,
        taskTitle: String?,
        categoryId: String?,
        sessionMode: String,
        phase: String,
        targetDurationSeconds: Int?,
        emitJournalEvent: Boolean,
    ): ActiveSession {
        // Recover first in case stale pre-reboot state existed.
        recoverIfRebooted(context)

        val nowElapsed = SystemClock.elapsedRealtime()
        val nowWall = System.currentTimeMillis()
        val curBoot = getCurrentBootCount(context)
        val config = getWidgetConfig(context)

        val resolvedTaskId = taskId ?: config.selectedTaskId
        val resolvedTitle = taskTitle ?: config.selectedTaskTitle
        val resolvedCategoryId = categoryId ?: config.selectedCategoryId

        val created = ActiveSession(
            sessionId = sessionId ?: UUID.randomUUID().toString(),
            taskId = resolvedTaskId,
            taskTitle = resolvedTitle,
            categoryId = resolvedCategoryId,
            sessionMode = sessionMode,
            phase = phase,
            targetDurationSeconds = targetDurationSeconds,
            status = STATUS_RUNNING,
            bootCount = curBoot,
            startedAtWallUtcMs = nowWall,
            segmentStartElapsedMs = nowElapsed,
            accumulatedFocusedBeforeSegmentMs = 0L,
            lastKnownElapsedMs = nowElapsed,
            lastKnownWallUtcMs = nowWall,
            localDateStarted = formatLocalDateKey(nowWall),
            interruptedByReboot = false,
        )
        saveActiveSession(context, created)
        if (emitJournalEvent) {
            appendJournalEvent(
                context = context,
                type = EVENT_START,
                session = created,
                wallUtcMs = nowWall,
                elapsedMs = nowElapsed,
                bootCount = curBoot,
                focusedDurationSeconds = 0,
                reason = REASON_USER,
            )
        }
        return created
    }

    @Synchronized
    fun pauseSession(
        context: Context,
        emitJournalEvent: Boolean,
    ): ActiveSession? {
        val current = recoverIfRebooted(context) ?: return null
        if (current.status != STATUS_RUNNING) return current

        val nowElapsed = SystemClock.elapsedRealtime()
        val nowWall = System.currentTimeMillis()
        val curBoot = getCurrentBootCount(context)
        val totalFocusedMs = current.computeFocusedMs(nowElapsed)

        val paused = current.copy(
            status = STATUS_PAUSED,
            bootCount = curBoot,
            segmentStartElapsedMs = nowElapsed,
            accumulatedFocusedBeforeSegmentMs = totalFocusedMs,
            lastKnownElapsedMs = nowElapsed,
            lastKnownWallUtcMs = nowWall,
            interruptedByReboot = false,
        )
        saveActiveSession(context, paused)
        if (emitJournalEvent) {
            appendJournalEvent(
                context = context,
                type = EVENT_PAUSE,
                session = paused,
                wallUtcMs = nowWall,
                elapsedMs = nowElapsed,
                bootCount = curBoot,
                focusedDurationSeconds = (totalFocusedMs / 1000L).toInt().coerceAtLeast(0),
                reason = REASON_USER,
            )
        }
        return paused
    }

    @Synchronized
    fun resumeSession(
        context: Context,
        emitJournalEvent: Boolean,
    ): ActiveSession? {
        val current = recoverIfRebooted(context) ?: return null
        if (current.status == STATUS_RUNNING) return current

        val nowElapsed = SystemClock.elapsedRealtime()
        val nowWall = System.currentTimeMillis()
        val curBoot = getCurrentBootCount(context)

        val resumed = current.copy(
            status = STATUS_RUNNING,
            bootCount = curBoot,
            segmentStartElapsedMs = nowElapsed,
            lastKnownElapsedMs = nowElapsed,
            lastKnownWallUtcMs = nowWall,
            interruptedByReboot = false,
        )
        saveActiveSession(context, resumed)
        if (emitJournalEvent) {
            appendJournalEvent(
                context = context,
                type = EVENT_RESUME,
                session = resumed,
                wallUtcMs = nowWall,
                elapsedMs = nowElapsed,
                bootCount = curBoot,
                focusedDurationSeconds = (resumed.accumulatedFocusedBeforeSegmentMs / 1000L).toInt().coerceAtLeast(0),
                reason = REASON_USER,
            )
        }
        return resumed
    }

    @Synchronized
    fun finishSession(
        context: Context,
        emitJournalEvent: Boolean,
        overrideFocusedSeconds: Int? = null,
    ): ActiveSession? {
        val current = recoverIfRebooted(context) ?: return null
        val nowElapsed = SystemClock.elapsedRealtime()
        val nowWall = System.currentTimeMillis()
        val curBoot = getCurrentBootCount(context)

        val focusedSec = overrideFocusedSeconds ?: current.computeFocusedSeconds(nowElapsed)
        val today = formatLocalDateKey(nowWall)
        val cfg = getWidgetConfig(context)
        val updatedTodaySec = if (current.phase == PHASE_FOCUS) {
            cfg.effectiveTodayBaselineSeconds(nowWall) + focusedSec
        } else {
            cfg.effectiveTodayBaselineSeconds(nowWall)
        }
        updateWidgetConfig(
            context,
            cfg.copy(
                todayCompletedFocusSeconds = updatedTodaySec,
                todayDateKey = today,
            ),
        )

        clearActiveSession(context)
        if (emitJournalEvent) {
            appendJournalEvent(
                context = context,
                type = EVENT_FINISH,
                session = current.copy(status = STATUS_COMPLETED),
                wallUtcMs = nowWall,
                elapsedMs = nowElapsed,
                bootCount = curBoot,
                focusedDurationSeconds = focusedSec,
                reason = REASON_USER,
            )
        }
        return current
    }

    @Synchronized
    fun discardSession(
        context: Context,
        emitJournalEvent: Boolean,
    ): ActiveSession? {
        val current = recoverIfRebooted(context) ?: return null
        val nowElapsed = SystemClock.elapsedRealtime()
        val nowWall = System.currentTimeMillis()
        val curBoot = getCurrentBootCount(context)

        clearActiveSession(context)
        if (emitJournalEvent) {
            appendJournalEvent(
                context = context,
                type = EVENT_DISCARD,
                session = current.copy(status = STATUS_DISCARDED),
                wallUtcMs = nowWall,
                elapsedMs = nowElapsed,
                bootCount = curBoot,
                focusedDurationSeconds = current.computeFocusedSeconds(nowElapsed),
                reason = REASON_USER,
            )
        }
        return current
    }

    /** Writes periodic monotonic + UTC checkpoint while running (for reboot recovery). */
    @Synchronized
    fun writeRunningCheckpoint(context: Context): ActiveSession? {
        val current = recoverIfRebooted(context) ?: return null
        if (current.status != STATUS_RUNNING) return current
        val nowElapsed = SystemClock.elapsedRealtime()
        val nowWall = System.currentTimeMillis()
        val updated = current.copy(
            lastKnownElapsedMs = nowElapsed,
            lastKnownWallUtcMs = nowWall,
        )
        saveActiveSession(context, updated)
        return updated
    }

    @Synchronized
    fun getPendingJournalEvents(context: Context): List<JSONObject> {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val raw = prefs.getString(KEY_JOURNAL_EVENTS, null) ?: return emptyList()
        return try {
            val array = JSONArray(raw)
            buildList(array.length()) {
                for (i in 0 until array.length()) {
                    array.optJSONObject(i)?.let { add(it) }
                }
            }
        } catch (_: Exception) {
            emptyList()
        }
    }

    @Synchronized
    fun acknowledgeJournalEvents(context: Context, maxSeq: Long) {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val raw = prefs.getString(KEY_JOURNAL_EVENTS, null) ?: return
        try {
            val array = JSONArray(raw)
            val remaining = JSONArray()
            for (i in 0 until array.length()) {
                val item = array.optJSONObject(i) ?: continue
                if (item.optLong("seq", -1L) > maxSeq) {
                    remaining.put(item)
                }
            }
            prefs.edit().putString(KEY_JOURNAL_EVENTS, remaining.toString()).commit()
        } catch (_: Exception) {
            // Leave queue intact if unreadable.
        }
    }

    @Synchronized
    fun buildSnapshotJson(context: Context): JSONObject {
        val session = recoverIfRebooted(context)
        val config = getWidgetConfig(context)
        val events = getPendingJournalEvents(context)
        val eventsArray = JSONArray()
        events.forEach { eventsArray.put(it) }
        val curElapsed = SystemClock.elapsedRealtime()
        return JSONObject().apply {
            if (session != null) {
                put("activeSession", session.toJson(curElapsed))
            } else {
                put("activeSession", JSONObject.NULL)
            }
            put("widgetConfig", config.toJson())
            put("pendingJournalEvents", eventsArray)
            put("bootCount", getCurrentBootCount(context))
            put("elapsedRealtimeMs", curElapsed)
            put("nowWallUtcMs", System.currentTimeMillis())
        }
    }

    fun formatDuration(seconds: Int): String {
        val safe = max(0, seconds)
        val hours = safe / 3600
        val minutes = (safe % 3600) / 60
        val secs = safe % 60
        return if (hours > 0) {
            String.format(Locale.US, "%02d:%02d:%02d", hours, minutes, secs)
        } else {
            String.format(Locale.US, "%02d:%02d", minutes, secs)
        }
    }

    fun formatCompactTotal(seconds: Int): String {
        val safe = max(0, seconds)
        val totalMinutes = safe / 60
        val hours = totalMinutes / 60
        val mins = totalMinutes % 60
        return when {
            hours > 0 && mins > 0 -> "${hours}h ${mins}m"
            hours > 0 -> "${hours}h"
            totalMinutes > 0 -> "${totalMinutes}m"
            safe > 0 -> "<1m"
            else -> "0m"
        }
    }

    fun formatLocalDateKey(utcMs: Long): String {
        val fmt = SimpleDateFormat("yyyy-MM-dd", Locale.US)
        fmt.timeZone = TimeZone.getDefault()
        return fmt.format(Date(utcMs))
    }

    private fun appendJournalEvent(
        context: Context,
        type: String,
        session: ActiveSession,
        wallUtcMs: Long,
        elapsedMs: Long,
        bootCount: Int,
        focusedDurationSeconds: Int,
        reason: String,
    ) {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val nextSeq = prefs.getLong(KEY_NEXT_SEQ, 0L) + 1L
        val eventObj = JSONObject().apply {
            put("seq", nextSeq)
            put("eventId", UUID.randomUUID().toString())
            put("sessionId", session.sessionId)
            put("type", type)
            put("wallUtcMs", wallUtcMs)
            put("elapsedMs", elapsedMs)
            put("bootCount", bootCount)
            if (session.taskId != null) put("taskId", session.taskId) else put("taskId", JSONObject.NULL)
            if (session.taskTitle != null) put("taskTitleSnapshot", session.taskTitle) else put("taskTitleSnapshot", JSONObject.NULL)
            if (session.categoryId != null) put("categoryIdSnapshot", session.categoryId) else put("categoryIdSnapshot", JSONObject.NULL)
            put("mode", session.sessionMode)
            put("phase", session.phase)
            if (session.targetDurationSeconds != null) {
                put("targetDurationSeconds", session.targetDurationSeconds)
            } else {
                put("targetDurationSeconds", JSONObject.NULL)
            }
            put("focusedDurationSeconds", focusedDurationSeconds)
            put("reason", reason)
            put("localDateStarted", session.localDateStarted)
        }

        val existing = try {
            JSONArray(prefs.getString(KEY_JOURNAL_EVENTS, "[]"))
        } catch (_: Exception) {
            JSONArray()
        }
        existing.put(eventObj)

        prefs.edit()
            .putLong(KEY_NEXT_SEQ, nextSeq)
            .putString(KEY_JOURNAL_EVENTS, existing.toString())
            .commit()

        eventListener?.invoke(eventObj)
    }

    private fun loadActiveSession(context: Context): ActiveSession? {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val raw = prefs.getString(KEY_ACTIVE_SESSION, null) ?: return null
        return try {
            ActiveSession.fromJson(JSONObject(raw))
        } catch (_: Exception) {
            null
        }
    }

    private fun saveActiveSession(context: Context, session: ActiveSession) {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        prefs.edit().putString(KEY_ACTIVE_SESSION, session.toJson().toString()).commit()
    }

    private fun clearActiveSession(context: Context) {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        prefs.edit().remove(KEY_ACTIVE_SESSION).commit()
    }

    private fun JSONObject.optStringOrNull(key: String): String? {
        if (isNull(key)) return null
        val value = optString(key, "")
        return value.ifEmpty { null }
    }

    const val STATUS_RUNNING = "running"
    const val STATUS_PAUSED = "paused"
    const val STATUS_COMPLETED = "completed"
    const val STATUS_DISCARDED = "discarded"

    const val MODE_STOPWATCH = "stopwatch"
    const val MODE_POMODORO_25 = "pomodoro_25_5"
    const val MODE_POMODORO_50 = "pomodoro_50_10"
    const val MODE_POMODORO_CUSTOM = "pomodoro_custom"

    const val PHASE_FOCUS = "focus"
    const val PHASE_BREAK = "break"

    const val EVENT_START = "start"
    const val EVENT_PAUSE = "pause"
    const val EVENT_RESUME = "resume"
    const val EVENT_FINISH = "finish"
    const val EVENT_DISCARD = "discard"
    const val EVENT_REBOOT_PAUSE = "reboot_pause"

    const val REASON_USER = "user"
    const val REASON_DEVICE_REBOOT = "device_reboot"
}
