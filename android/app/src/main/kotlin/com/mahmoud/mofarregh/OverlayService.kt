package com.mahmoud.mofarregh

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.IBinder
import android.provider.Settings
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast

/**
 * Small floating card over whatever app the user is in (typically WhatsApp
 * right after sharing a voice note). It shows the transcription state and then
 * the text, with copy and close buttons.
 *
 * Runs as a dataSync foreground service because Android requires a service with
 * a declared type to hold a long-lived overlay, and because transcription can
 * outlast the activity.
 */
class OverlayService : Service() {
    private var windowManager: WindowManager? = null
    private var root: LinearLayout? = null
    private var statusView: TextView? = null
    private var bodyView: TextView? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        instance = this
        startInForeground()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val text = intent?.getStringExtra(EXTRA_TEXT).orEmpty()
        if (!showOverlay()) {
            stopSelf()
            return START_NOT_STICKY
        }
        setBody(text)
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        instance = null
        removeOverlay()
        super.onDestroy()
    }

    private fun startInForeground() {
        val manager = getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            if (manager.getNotificationChannel(CHANNEL_ID) == null) {
                manager.createNotificationChannel(
                    NotificationChannel(CHANNEL_ID, "مُفرِّغ", NotificationManager.IMPORTANCE_LOW),
                )
            }
        }
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        val notification = builder
            .setContentTitle("مُفرِّغ")
            .setContentText("جاري التفريغ…")
            .setSmallIcon(android.R.drawable.stat_sys_upload)
            .setOngoing(true)
            .build()

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun showOverlay(): Boolean {
        if (!Settings.canDrawOverlays(this)) return false
        if (root != null) return true

        val manager = getSystemService(Context.WINDOW_SERVICE) as WindowManager
        windowManager = manager

        val card = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(28, 22, 28, 18)
            background = GradientDrawable().apply {
                cornerRadius = 34f
                setColor(Color.parseColor("#F21F2933"))
                setStroke(2, Color.parseColor("#334155"))
            }
        }

        val header = TextView(this).apply {
            text = "مُفرِّغ"
            setTextColor(Color.WHITE)
            textSize = 13f
            setPadding(0, 0, 0, 8)
        }

        statusView = TextView(this).apply {
            setTextColor(Color.parseColor("#7DD3C0"))
            textSize = 12f
            setPadding(0, 0, 0, 6)
        }

        bodyView = TextView(this).apply {
            setTextColor(Color.WHITE)
            textSize = 13f
            maxLines = 6
            setTextIsSelectable(true)
        }

        val buttons = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.END
            setPadding(0, 12, 0, 0)
        }

        val copyButton = Button(this).apply {
            text = "نسخ"
            setOnClickListener { copyBody() }
        }
        val closeButton = Button(this).apply {
            text = "قفل"
            setOnClickListener { stopSelf() }
        }
        buttons.addView(copyButton)
        buttons.addView(closeButton)

        card.addView(header)
        card.addView(statusView)
        card.addView(bodyView)
        card.addView(buttons)

        val type = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
        } else {
            @Suppress("DEPRECATION")
            WindowManager.LayoutParams.TYPE_PHONE
        }
        val params = WindowManager.LayoutParams(
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.WRAP_CONTENT,
            type,
            WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL or
                WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            x = 24
            y = 160
        }

        return try {
            manager.addView(card, params)
            root = card
            true
        } catch (error: Exception) {
            root = null
            false
        }
    }

    private fun setBody(text: String) {
        bodyView?.text = text
        statusView?.text = if (text.isEmpty()) "جاري التفريغ…" else ""
    }

    private fun copyBody() {
        val text = bodyView?.text?.toString().orEmpty()
        if (text.isEmpty()) return
        val clipboard = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
        clipboard.setPrimaryClip(ClipData.newPlainText("مُفرِّغ", text))
        Toast.makeText(this, "النص اتنسخ", Toast.LENGTH_SHORT).show()
    }

    private fun removeOverlay() {
        val view = root ?: return
        try {
            windowManager?.removeView(view)
        } catch (_: Exception) {
            // Already detached.
        }
        root = null
    }

    companion object {
        const val EXTRA_TEXT = "text"
        private const val CHANNEL_ID = "mofarregh_overlay"
        private const val NOTIFICATION_ID = 4711

        @Volatile
        private var instance: OverlayService? = null

        fun updateText(text: String) {
            instance?.setBody(text)
        }
    }
}
