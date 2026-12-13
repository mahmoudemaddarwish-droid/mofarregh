package com.mahmoud.mofarregh

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Color
import android.graphics.drawable.ColorDrawable
import android.graphics.drawable.GradientDrawable
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.provider.OpenableColumns
import android.provider.Settings
import android.view.Gravity
import android.view.View
import android.widget.Button
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import java.io.File

/**
 * The share target. Normally it is invisible: it copies the shared file, hands
 * it to the transcription service and closes, so the app never opens over the
 * chat the user is in.
 *
 * The one exception is permissions. A share can arrive before the user ever
 * granted the floating card, so the first share shows one short card with the
 * missing permissions, opens the system screen for each one, and carries on
 * with the transcription by itself as soon as the user comes back.
 */
class ShareReceiverActivity : Activity() {
    private val paths = ArrayList<String>()
    private val names = ArrayList<String>()
    private var started = false
    private var pending: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState != null) {
            finish()
            return
        }
        val uris = collectUris(intent)
        if (uris.isEmpty()) {
            finish()
            return
        }

        // The content:// URI is only readable while this activity holds it, so
        // the file is copied before anything else can take the user away.
        Thread {
            for (uri in uris) {
                val copied = copyUri(uri) ?: continue
                paths.add(copied.first)
                names.add(copied.second)
            }
            runOnUiThread {
                if (paths.isEmpty()) {
                    finish()
                } else if (missing().isEmpty()) {
                    startTranscription()
                } else {
                    showPermissionCard()
                }
            }
        }.start()
    }

    override fun onBackPressed() {
        // Backing out of the permission card is not a reason to drop the share.
        startTranscription()
    }

    // ---- permissions -------------------------------------------------------

    private fun needsOverlay(): Boolean = !Settings.canDrawOverlays(this)

    private fun needsNotifications(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return false
        return checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED
    }

    private fun needsBattery(): Boolean {
        val power = getSystemService(Context.POWER_SERVICE) as PowerManager
        return !power.isIgnoringBatteryOptimizations(packageName)
    }

    /** The two the card actually needs; the battery exemption is optional. */
    private fun missing(): List<String> {
        val items = ArrayList<String>()
        if (needsOverlay()) items.add(OVERLAY)
        if (needsNotifications()) items.add(NOTIFICATIONS)
        return items
    }

    private fun showPermissionCard() {
        window.setBackgroundDrawable(ColorDrawable(Color.parseColor("#99000000")))

        val card = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            layoutDirection = View.LAYOUT_DIRECTION_RTL
            setPadding(dp(22), dp(20), dp(22), dp(14))
            background = GradientDrawable().apply {
                cornerRadius = dp(20).toFloat()
                setColor(Color.parseColor("#1F2933"))
                setStroke(dp(1), Color.parseColor("#334155"))
            }
        }

        card.addView(TextView(this).apply {
            text = "خطوة صغيرة قبل ما نبدأ"
            setTextColor(Color.WHITE)
            textSize = 16f
        })
        card.addView(TextView(this).apply {
            text = "مُفرِّغ بيوري الكارت فوق واتساب، ومحتاج الصلاحيات دي مرة واحدة بس. " +
                "التفريغ هيكمل لوحده بعد ما ترجع."
            setTextColor(Color.parseColor("#CBD5E1"))
            textSize = 13f
            setPadding(0, dp(8), 0, dp(10))
        })

        if (needsOverlay()) {
            card.addView(
                action("اسمح بالطبقة العائمة") {
                    pending = OVERLAY
                    openSettings(
                        Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:$packageName")),
                    )
                },
            )
        }
        if (needsNotifications()) {
            card.addView(
                action("اسمح بالإشعارات") {
                    pending = NOTIFICATIONS
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), REQUEST_NOTIFICATIONS)
                    }
                },
            )
        }
        if (needsBattery() && !batteryAsked()) {
            card.addView(
                action("استثني البطارية") {
                    markBatteryAsked()
                    pending = BATTERY
                    openSettings(
                        Intent(
                            Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                            Uri.parse("package:$packageName"),
                        ),
                    )
                },
            )
        }
        card.addView(
            action("كمّل التفريغ دلوقتي") { startTranscription() },
        )

        val container = FrameLayout(this).apply {
            setPadding(dp(20), dp(24), dp(20), dp(24))
        }
        container.addView(
            card,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
            ).apply { gravity = Gravity.BOTTOM },
        )
        setContentView(container)
    }

    private fun action(label: String, onClick: () -> Unit): Button {
        return Button(this).apply {
            text = label
            layoutDirection = View.LAYOUT_DIRECTION_RTL
            setOnClickListener { onClick() }
        }
    }

    private fun openSettings(intent: Intent) {
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        @Suppress("DEPRECATION")
        startActivityForResult(intent, REQUEST_SETTINGS)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQUEST_SETTINGS) afterPermission()
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQUEST_NOTIFICATIONS) afterPermission()
    }

    /**
     * The user came back from a system screen: keep going by ourselves when
     * that permission is now granted, otherwise leave the card up with the
     * remaining items.
     */
    private fun afterPermission() {
        if (started) return
        val granted = when (pending) {
            OVERLAY -> !needsOverlay()
            NOTIFICATIONS -> !needsNotifications()
            BATTERY -> !needsBattery()
            else -> false
        }
        pending = null
        if (granted || missing().isEmpty()) {
            startTranscription()
        } else {
            showPermissionCard()
        }
    }

    private fun batteryAsked(): Boolean =
        getSharedPreferences(PREFS, Context.MODE_PRIVATE).getBoolean(KEY_BATTERY, false)

    private fun markBatteryAsked() {
        getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putBoolean(KEY_BATTERY, true).apply()
    }

    // ---- the share itself --------------------------------------------------

    private fun startTranscription() {
        if (started) return
        started = true
        if (paths.isNotEmpty()) {
            val service = Intent(this, OverlayService::class.java)
                .putStringArrayListExtra(OverlayService.EXTRA_PATHS, paths)
                .putStringArrayListExtra(OverlayService.EXTRA_NAMES, names)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                startForegroundService(service)
            } else {
                startService(service)
            }
        }
        finish()
    }

    private fun collectUris(intent: Intent?): List<Uri> {
        if (intent == null) return emptyList()
        return when (intent.action) {
            Intent.ACTION_SEND -> {
                @Suppress("DEPRECATION")
                val uri = intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)
                listOfNotNull(uri)
            }
            Intent.ACTION_SEND_MULTIPLE -> {
                @Suppress("DEPRECATION")
                intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM).orEmpty()
            }
            Intent.ACTION_VIEW -> listOfNotNull(intent.data)
            else -> emptyList()
        }
    }

    /** Copies the shared stream into the cache and returns its path and name. */
    private fun copyUri(uri: Uri): Pair<String, String>? {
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
            target.absolutePath to safeName
        } catch (error: Exception) {
            null
        }
    }

    private fun dp(value: Int): Int = (value * resources.displayMetrics.density).toInt()

    private companion object {
        const val OVERLAY = "overlay"
        const val NOTIFICATIONS = "notifications"
        const val BATTERY = "battery"
        const val REQUEST_SETTINGS = 4801
        const val REQUEST_NOTIFICATIONS = 4802
        const val PREFS = "share_permissions"
        const val KEY_BATTERY = "battery_asked"
    }
}
