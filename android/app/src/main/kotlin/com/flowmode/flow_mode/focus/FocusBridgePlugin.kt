package com.flowmode.flow_mode.focus

import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject

/**
 * Registers the `MethodChannel` and `EventChannel` connecting Flutter's Focus engine
 * with native [FocusSessionStore], [FocusTimerService], and [FocusWidgetProvider].
 */
class FocusBridgePlugin(
    private val context: Context,
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    private val mainHandler = Handler(Looper.getMainLooper())
    private var eventSink: EventChannel.EventSink? = null
    private var pendingRoute: String? = null

    fun attach(flutterEngine: FlutterEngine, launchIntent: Intent?) {
        extractRouteFromIntent(launchIntent)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            METHOD_CHANNEL,
        ).setMethodCallHandler(this)

        EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            EVENT_CHANNEL,
        ).setStreamHandler(this)
    }

    fun handleNewIntent(intent: Intent?) {
        val route = intent?.getStringExtra(FocusNotificationHelper.EXTRA_ROUTE) ?: return
        pendingRoute = route
        emitToFlutter(
            JSONObject().apply {
                put("eventType", "navigate")
                put("route", route)
            },
        )
    }

    private fun extractRouteFromIntent(intent: Intent?) {
        val route = intent?.getStringExtra(FocusNotificationHelper.EXTRA_ROUTE)
        if (!route.isNullOrEmpty()) {
            pendingRoute = route
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getState" -> {
                result.success(FocusSessionStore.buildSnapshotJson(context).toString())
            }

            "consumeInitialRoute" -> {
                val route = pendingRoute
                pendingRoute = null
                result.success(route)
            }

            "startSession" -> {
                val sessionId = call.argument<String>("sessionId")
                val taskId = call.argument<String>("taskId")
                val taskTitle = call.argument<String>("taskTitle")
                val categoryId = call.argument<String>("categoryId")
                val sessionMode = call.argument<String>("sessionMode")
                    ?: FocusSessionStore.MODE_STOPWATCH
                val phase = call.argument<String>("phase")
                    ?: FocusSessionStore.PHASE_FOCUS
                val targetDurationSeconds = call.argument<Int>("targetDurationSeconds")

                val created = FocusSessionStore.startSession(
                    context = context,
                    sessionId = sessionId,
                    taskId = taskId,
                    taskTitle = taskTitle,
                    categoryId = categoryId,
                    sessionMode = sessionMode,
                    phase = phase,
                    targetDurationSeconds = targetDurationSeconds,
                    emitJournalEvent = false,
                )
                FocusTimerService.start(context)
                FocusWidgetProvider.refreshAllWidgets(context)
                result.success(created.toJson().toString())
            }

            "pauseSession" -> {
                val paused = FocusSessionStore.pauseSession(context, emitJournalEvent = false)
                FocusTimerService.stop(context)
                if (paused != null) {
                    FocusNotificationHelper.showPausedNotification(context, paused)
                } else {
                    FocusNotificationHelper.cancelTimerNotification(context)
                }
                FocusWidgetProvider.refreshAllWidgets(context)
                result.success(paused?.toJson()?.toString())
            }

            "resumeSession" -> {
                val resumed = FocusSessionStore.resumeSession(context, emitJournalEvent = false)
                if (resumed != null && resumed.status == FocusSessionStore.STATUS_RUNNING) {
                    FocusTimerService.start(context)
                }
                FocusWidgetProvider.refreshAllWidgets(context)
                result.success(resumed?.toJson()?.toString())
            }

            "finishSession" -> {
                val focusedOverride = call.argument<Int>("focusedDurationSeconds")
                FocusSessionStore.finishSession(
                    context = context,
                    emitJournalEvent = false,
                    overrideFocusedSeconds = focusedOverride,
                )
                FocusTimerService.stop(context)
                FocusNotificationHelper.cancelTimerNotification(context)
                FocusWidgetProvider.refreshAllWidgets(context)
                result.success(true)
            }

            "discardSession" -> {
                FocusSessionStore.discardSession(context, emitJournalEvent = false)
                FocusTimerService.stop(context)
                FocusNotificationHelper.cancelTimerNotification(context)
                FocusWidgetProvider.refreshAllWidgets(context)
                result.success(true)
            }

            "syncWidgetConfig" -> {
                val current = FocusSessionStore.getWidgetConfig(context)
                val updated = FocusSessionStore.WidgetConfig(
                    selectedTaskId = call.argument<String>("selectedTaskId"),
                    selectedTaskTitle = call.argument<String>("selectedTaskTitle"),
                    selectedCategoryId = call.argument<String>("selectedCategoryId"),
                    todayCompletedFocusSeconds =
                        call.argument<Int>("todayCompletedFocusSeconds") ?: current.todayCompletedFocusSeconds,
                    todayDateKey = call.argument<String>("todayDateKey") ?: current.todayDateKey,
                    defaultTimerMode = call.argument<String>("defaultTimerMode") ?: current.defaultTimerMode,
                    defaultTargetSeconds = call.argument<Int>("defaultTargetSeconds"),
                )
                FocusSessionStore.updateWidgetConfig(context, updated)
                FocusWidgetProvider.refreshAllWidgets(context)
                result.success(true)
            }

            "acknowledgeJournalEvents" -> {
                val maxSeqNum = call.argument<Number>("maxSeq")?.toLong() ?: -1L
                if (maxSeqNum >= 0L) {
                    FocusSessionStore.acknowledgeJournalEvents(context, maxSeqNum)
                }
                result.success(true)
            }

            else -> result.notImplemented()
        }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
        FocusSessionStore.setEventListener { payload ->
            emitToFlutter(
                JSONObject().apply {
                    put("eventType", "journal")
                    put("event", payload)
                },
            )
        }
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
        FocusSessionStore.setEventListener(null)
    }

    private fun emitToFlutter(payload: JSONObject) {
        mainHandler.post {
            eventSink?.success(payload.toString())
        }
    }

    companion object {
        const val METHOD_CHANNEL = "com.flowmode.app/focus_bridge"
        const val EVENT_CHANNEL = "com.flowmode.app/focus_events"
    }
}
