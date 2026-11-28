package com.flowmode.flow_mode

import android.content.Intent
import com.flowmode.flow_mode.backup.BackupFilePlugin
import com.flowmode.flow_mode.focus.FocusBridgePlugin
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.TimeZone

class MainActivity : FlutterActivity() {
    private var focusBridgePlugin: FocusBridgePlugin? = null
    private var backupFilePlugin: BackupFilePlugin? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.flowmode.app/device_timezone",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getLocalTimezone" -> result.success(TimeZone.getDefault().id)
                else -> result.notImplemented()
            }
        }

        val focusPlugin = FocusBridgePlugin(applicationContext)
        focusPlugin.attach(flutterEngine, intent)
        focusBridgePlugin = focusPlugin

        val backupPlugin = BackupFilePlugin(this)
        backupPlugin.attach(flutterEngine)
        backupFilePlugin = backupPlugin
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        focusBridgePlugin?.handleNewIntent(intent)
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (backupFilePlugin?.handleActivityResult(requestCode, resultCode, data) == true) {
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }
}
