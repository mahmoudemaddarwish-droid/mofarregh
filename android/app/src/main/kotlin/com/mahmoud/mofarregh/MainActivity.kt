package com.mahmoud.mofarregh

import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.provider.OpenableColumns
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Receives audio shared from other apps (WhatsApp voice notes and documents,
 * Files, players) and hands the Dart side a real file path.
 *
 * The `content://` URI is only readable through the ContentResolver, so the
 * bytes are copied into the app cache here. Nothing is uploaded from here; the
 * Dart side decides what to do and asks the user before spending anything.
 */
class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private val pending = mutableListOf<Map<String, Any?>>()
    private var initialConsumed = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val methodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        channel = methodChannel
        methodChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "initialShare" -> {
                    if (!initialConsumed) {
                        initialConsumed = true
                        collectFromIntent(intent)
                    }
                    result.success(pending.toList())
                    pending.clear()
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // The Dart side asks for the launch intent itself in initialShare().
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val before = pending.size
        collectFromIntent(intent)
        if (pending.size > before && channel != null) {
            channel?.invokeMethod("share", pending.toList())
            pending.clear()
        }
    }

    private fun collectFromIntent(intent: Intent?) {
        if (intent == null) return
        when (intent.action) {
            Intent.ACTION_SEND -> {
                @Suppress("DEPRECATION")
                val uri = intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)
                if (uri != null) copyUri(uri)?.let { pending.add(it) }
            }
            Intent.ACTION_SEND_MULTIPLE -> {
                @Suppress("DEPRECATION")
                val uris = intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)
                uris?.forEach { uri -> copyUri(uri)?.let { pending.add(it) } }
            }
            Intent.ACTION_VIEW -> {
                intent.data?.let { uri -> copyUri(uri)?.let { pending.add(it) } }
            }
        }
    }

    private fun copyUri(uri: Uri): Map<String, Any?>? {
        return try {
            var name: String? = null
            contentResolver.query(uri, null, null, null, null)?.use { cursor ->
                val index = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (index >= 0 && cursor.moveToFirst()) {
                    name = cursor.getString(index)
                }
            }
            // WhatsApp sometimes shares a nameless stream.
            val safeName = (name ?: "shared-audio-${System.currentTimeMillis()}")
                .replace('/', '_')
            val dir = File(cacheDir, "incoming").apply { mkdirs() }
            val target = File(dir, safeName)
            contentResolver.openInputStream(uri)?.use { input ->
                target.outputStream().use { output -> input.copyTo(output) }
            } ?: return null
            mapOf(
                "path" to target.absolutePath,
                "name" to safeName,
                "bytes" to target.length(),
                "mimeType" to (contentResolver.getType(uri) ?: ""),
            )
        } catch (error: Exception) {
            null
        }
    }

    private companion object {
        const val CHANNEL = "mofarregh/share"
    }
}
