package com.mahmoud.mofarregh

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * The app screen. Sharing does not come through here: a shared voice note goes
 * to ShareReceiverActivity and then to OverlayService, so the app never opens.
 *
 * This class only bridges the floating card's permissions and state to Dart.
 */
class MainActivity : FlutterActivity() {
    private var overlayChannel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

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
                            OverlayService.requestHide(this)
                            result.success(null)
                        }
                        // The share service transcribes without a Dart engine,
                        // so it needs the key and the data folder natively.
                        "storeKey" -> {
                            WorkerKeyStore.save(this, call.argument<String>("key").orEmpty())
                            result.success(null)
                        }
                        "setDataRoot" -> {
                            getSharedPreferences(SHARE_PREFS, Context.MODE_PRIVATE)
                                .edit()
                                .putString(
                                    NativeTranscriber.KEY_DATA_ROOT,
                                    call.argument<String>("path").orEmpty(),
                                )
                                .apply()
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
        // Nothing to collect here: shares never reach this activity.
    }

    private companion object {
        const val OVERLAY_CHANNEL = "mofarregh/overlay"
        const val SHARE_PREFS = "share_permissions"
        const val NOTIFICATION_REQUEST = 4712
    }
}
