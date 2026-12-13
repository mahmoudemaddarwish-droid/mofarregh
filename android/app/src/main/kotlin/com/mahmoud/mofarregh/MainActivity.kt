package com.mahmoud.mofarregh

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.PowerManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.OpenableColumns
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Bridges three Android things to Dart:
 *  - audio shared from other apps (WhatsApp voice notes and documents)
 *  - the floating overlay permission and service
 *
 * The `content://` URI is only readable through the ContentResolver, so the
 * bytes are copied into the app cache here. Nothing is uploaded from here; the
 * Dart side decides what to do and asks the user before spending anything.
 */
class MainActivity : FlutterActivity() {
    private var shareChannel: MethodChannel? = null
    private var overlayChannel: MethodChannel? = null
    private val pending = mutableListOf<Map<String, Any?>>()
    private var initialConsumed = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        shareChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SHARE_CHANNEL)
            .also { channel ->
                channel.setMethodCallHandler { call, result ->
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

        overlayChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, OVERLAY_CHANNEL)
            .also { channel ->
                channel.setMethodCallHandler { call, result ->
                    when (call.method) {
                        "canDraw" -> result.success(Settings.canDrawOverlays(this))
                        "canPostNotifications" -> result.success(canPostNotifications())
                        "requestNotifications" -> {
                            requestNotifications()
                            result.success(null)
                        }
                        "isIgnoringBattery" -> result.success(isIgnoringBattery())
                        "requestBatteryExemption" -> {
                            requestBatteryExemption()
                            result.success(null)
                        }
                        "requestPermission" -> {
                            openOverlaySettings()
                            result.success(null)
                        }
                        "show" -> {
                            val text = call.argument<String>("text").orEmpty()
                            result.success(startOverlay(text))
                        }
                        "update" -> {
                            OverlayService.updateText(call.argument<String>("text").orEmpty())
                            result.success(null)
                        }
                        "hide" -> {
                            stopService(Intent(this, OverlayService::class.java))
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                }
            }
    }

    private fun canPostNotifications(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return true
        return checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
    }

    private fun requestNotifications() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), NOTIFICATION_REQUEST)
        }
    }

    private fun isIgnoringBattery(): Boolean {
        val power = getSystemService(Context.POWER_SERVICE) as PowerManager
        return power.isIgnoringBatteryOptimizations(packageName)
    }

    private fun requestBatteryExemption() {
        val intent = Intent(
            Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
            Uri.parse("package:$packageName"),
        )
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        startActivity(intent)
    }

    private fun openOverlaySettings() {
        val intent = Intent(
            Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
            Uri.parse("package:$packageName"),
        )
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        startActivity(intent)
    }

    private fun startOverlay(text: String): Boolean {
        if (!Settings.canDrawOverlays(this)) return false
        val intent = Intent(this, OverlayService::class.java).putExtra(OverlayService.EXTRA_TEXT, text)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            startForegroundService(intent)
        } else {
            startService(intent)
        }
        return true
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
        if (pending.size > before && shareChannel != null) {
            shareChannel?.invokeMethod("share", pending.toList())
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
        const val SHARE_CHANNEL = "mofarregh/share"
        const val OVERLAY_CHANNEL = "mofarregh/overlay"
        const val NOTIFICATION_REQUEST = 4712
    }
}
