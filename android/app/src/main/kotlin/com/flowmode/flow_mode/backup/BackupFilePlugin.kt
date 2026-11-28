package com.flowmode.flow_mode.backup

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import androidx.core.content.FileProvider
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.concurrent.Executors

/**
 * Native Android document picker, Storage Access Framework saver, and
 * FileProvider share-sheet channel for offline backup/CSV portability.
 */
class BackupFilePlugin(
    private val activity: Activity,
) : MethodChannel.MethodCallHandler {

    companion object {
        private const val CHANNEL = "com.flowmode.app/backup_files"
        private const val REQ_SAVE_DOCUMENT = 7101
        private const val REQ_PICK_DOCUMENT = 7102
        private const val MAX_IMPORT_BYTES = 25 * 1024 * 1024 // 25 MB safeguard
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val ioExecutor = Executors.newSingleThreadExecutor()

    private var pendingSaveResult: MethodChannel.Result? = null
    private var pendingSaveContent: String? = null
    private var pendingSaveSuggestedName: String? = null
    private var pendingPickResult: MethodChannel.Result? = null

    fun attach(flutterEngine: FlutterEngine) {
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            CHANNEL,
        ).setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "saveDocument" -> {
                val fileName = call.argument<String>("fileName") ?: "flow_mode_export.txt"
                val mimeType = call.argument<String>("mimeType") ?: "application/octet-stream"
                val content = call.argument<String>("content")
                if (content == null) {
                    result.error("INVALID_ARGS", "Missing export content", null)
                    return
                }
                if (pendingSaveResult != null || pendingPickResult != null) {
                    result.error("BUSY", "Another file operation is already in progress", null)
                    return
                }
                pendingSaveResult = result
                pendingSaveContent = content
                pendingSaveSuggestedName = fileName

                val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = mimeType
                    putExtra(Intent.EXTRA_TITLE, fileName)
                }
                activity.startActivityForResult(intent, REQ_SAVE_DOCUMENT)
            }

            "pickDocument" -> {
                if (pendingSaveResult != null || pendingPickResult != null) {
                    result.error("BUSY", "Another file operation is already in progress", null)
                    return
                }
                pendingPickResult = result

                val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = "*/*"
                    putExtra(
                        Intent.EXTRA_MIME_TYPES,
                        arrayOf("application/json", "text/plain", "application/octet-stream"),
                    )
                }
                activity.startActivityForResult(intent, REQ_PICK_DOCUMENT)
            }

            "shareFile" -> {
                val fileName = call.argument<String>("fileName") ?: "flow_mode_export.txt"
                val mimeType = call.argument<String>("mimeType") ?: "text/plain"
                val content = call.argument<String>("content")
                val subject = call.argument<String>("subject") ?: fileName
                if (content == null) {
                    result.error("INVALID_ARGS", "Missing share content", null)
                    return
                }

                ioExecutor.execute {
                    try {
                        val exportDir = File(activity.cacheDir, "exports").apply { mkdirs() }
                        val safeName = fileName.replace(Regex("[^A-Za-z0-9._-]"), "_")
                        val outFile = File(exportDir, safeName)
                        outFile.writeText(content, Charsets.UTF_8)

                        val authority = "${activity.packageName}.fileprovider"
                        val uri = FileProvider.getUriForFile(activity, authority, outFile)

                        mainHandler.post {
                            val sendIntent = Intent(Intent.ACTION_SEND).apply {
                                type = mimeType
                                putExtra(Intent.EXTRA_STREAM, uri)
                                putExtra(Intent.EXTRA_SUBJECT, subject)
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            }
                            activity.startActivity(Intent.createChooser(sendIntent, subject))
                            result.success(true)
                        }
                    } catch (t: Throwable) {
                        mainHandler.post {
                            result.error("SHARE_ERROR", t.message ?: "Failed to share file", null)
                        }
                    }
                }
            }

            else -> result.notImplemented()
        }
    }

    fun handleActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        return when (requestCode) {
            REQ_SAVE_DOCUMENT -> {
                val callback = pendingSaveResult
                val content = pendingSaveContent
                val suggestedName = pendingSaveSuggestedName
                pendingSaveResult = null
                pendingSaveContent = null
                pendingSaveSuggestedName = null

                if (callback == null) return true
                val uri = data?.data
                if (resultCode != Activity.RESULT_OK || uri == null || content == null) {
                    callback.success(mapOf("status" to "cancelled"))
                    return true
                }

                ioExecutor.execute {
                    try {
                        activity.contentResolver.openOutputStream(uri)?.use { stream ->
                            stream.write(content.toByteArray(Charsets.UTF_8))
                            stream.flush()
                        } ?: throw IllegalStateException("Unable to open destination file stream.")

                        val displayName = resolveDisplayName(uri) ?: suggestedName
                        mainHandler.post {
                            callback.success(
                                mapOf(
                                    "status" to "saved",
                                    "fileName" to displayName,
                                ),
                            )
                        }
                    } catch (t: Throwable) {
                        mainHandler.post {
                            callback.error("SAVE_ERROR", t.message ?: "Failed to save file", null)
                        }
                    }
                }
                true
            }

            REQ_PICK_DOCUMENT -> {
                val callback = pendingPickResult
                pendingPickResult = null
                if (callback == null) return true

                val uri = data?.data
                if (resultCode != Activity.RESULT_OK || uri == null) {
                    callback.success(mapOf("status" to "cancelled"))
                    return true
                }

                ioExecutor.execute {
                    try {
                        val bytes = readUriBytesBounded(uri)
                        val text = String(bytes, Charsets.UTF_8)
                        val displayName = resolveDisplayName(uri)
                        mainHandler.post {
                            callback.success(
                                mapOf(
                                    "status" to "picked",
                                    "fileName" to displayName,
                                    "content" to text,
                                ),
                            )
                        }
                    } catch (t: Throwable) {
                        mainHandler.post {
                            callback.error("PICK_ERROR", t.message ?: "Failed to read selected file", null)
                        }
                    }
                }
                true
            }

            else -> false
        }
    }

    private fun readUriBytesBounded(uri: Uri): ByteArray {
        val stream = activity.contentResolver.openInputStream(uri)
            ?: throw IllegalStateException("Unable to open selected file.")
        stream.use { input ->
            val buffer = ByteArray(16 * 1024)
            val output = ByteArrayOutputStream()
            var total = 0
            while (true) {
                val read = input.read(buffer)
                if (read <= 0) break
                total += read
                if (total > MAX_IMPORT_BYTES) {
                    throw IllegalStateException("Selected file exceeds the 25 MB backup limit.")
                }
                output.write(buffer, 0, read)
            }
            return output.toByteArray()
        }
    }

    private fun resolveDisplayName(uri: Uri): String? {
        activity.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
            if (cursor.moveToFirst()) {
                val index = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (index >= 0) {
                    return cursor.getString(index)
                }
            }
        }
        return uri.lastPathSegment
    }
}
