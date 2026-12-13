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
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Two jobs in one service, because Android lets a share arrive with no activity
 * on screen at all:
 *
 *  - it runs the transcription of a file shared from another app, in a headless
 *    Flutter engine, so the user never sees the app itself;
 *  - it draws the floating card over whatever app the user is in (typically
 *    WhatsApp right after sharing a voice note) and shows the state, then the
 *    text, with copy and close buttons.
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

    private var engine: FlutterEngine? = null
    private var workerChannel: MethodChannel? = null
    private val queue = ArrayDeque<SharedJob>()
    private var running = false
    private var expanded = false

    private data class SharedJob(val path: String, val name: String)

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        instance = this
        startInForeground()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val paths = intent?.getStringArrayListExtra(EXTRA_PATHS)
        if (!paths.isNullOrEmpty()) {
            val names = intent.getStringArrayListExtra(EXTRA_NAMES).orEmpty()
            paths.forEachIndexed { index, path ->
                queue.addLast(SharedJob(path, names.getOrNull(index) ?: File(path).name))
            }
            // The card is nice to have; the transcription runs either way, and
            // the notification is there when the overlay is not allowed.
            showOverlay()
            setBody("")
            setStatus("جاري التفريغ…")
            startWorker()
            return START_NOT_STICKY
        }

        val text = intent?.getStringExtra(EXTRA_TEXT).orEmpty()
        if (!showOverlay()) {
            if (isBusy()) {
                return START_NOT_STICKY
            }
            stopSelf()
            return START_NOT_STICKY
        }
        setBody(text)
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        instance = null
        removeOverlay()
        destroyEngine()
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

    // ---- the floating card -------------------------------------------------

    private fun showOverlay(): Boolean {
        if (!Settings.canDrawOverlays(this)) return false
        if (root != null) return true

        val manager = getSystemService(Context.WINDOW_SERVICE) as WindowManager
        windowManager = manager

        val card = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(28, 22, 28, 18)
            // The card speaks Arabic: lay it out right-to-left so the title,
            // the status and the button row all start from the right.
            layoutDirection = View.LAYOUT_DIRECTION_RTL
            background = GradientDrawable().apply {
                cornerRadius = 34f
                setColor(Color.parseColor("#F21F2933"))
                setStroke(2, Color.parseColor("#334155"))
            }
        }

        val header = TextView(this).apply {
            text = "مُفرِّغ  ·  اسحب لفوق"
            setTextColor(Color.WHITE)
            textSize = 13f
            setPadding(0, 0, 0, 8)
            forceRtl(this)
        }

        statusView = TextView(this).apply {
            setTextColor(Color.parseColor("#7DD3C0"))
            textSize = 12f
            setPadding(0, 0, 0, 6)
            forceRtl(this)
        }

        bodyView = TextView(this).apply {
            setTextColor(Color.WHITE)
            textSize = 13f
            maxLines = COMPACT_LINES
            setTextIsSelectable(true)
            // The transcript is Arabic, but it can start with a Latin word or a
            // number, so let the first strong character decide the direction.
            textDirection = View.TEXT_DIRECTION_FIRST_STRONG
            textAlignment = View.TEXT_ALIGNMENT_VIEW_START
        }

        val buttons = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            layoutDirection = View.LAYOUT_DIRECTION_RTL
            gravity = Gravity.START
            setPadding(0, 12, 0, 0)
        }

        val copyButton = Button(this).apply {
            text = "نسخ"
            setOnClickListener { copyBody() }
        }
        val closeButton = Button(this).apply {
            text = "قفل"
            setOnClickListener {
                if (isBusy()) {
                    removeOverlay()
                } else {
                    stopSelf()
                }
            }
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
            // Sits at the bottom, just above the navigation bar, so it never
            // covers the chat the user is reading.
            gravity = Gravity.BOTTOM or Gravity.START
            x = dp(8)
            y = bottomInset()
        }

        // Drag the header up to read the whole transcript, down to fold it back
        // into the compact card.
        header.setOnTouchListener { _, event -> handleDrag(event, params, card) }

        return try {
            manager.addView(card, params)
            root = card
            true
        } catch (error: Exception) {
            root = null
            false
        }
    }

    private var dragStartY = 0
    private var dragStartTouch = 0f
    private var dragMoved = false

    private fun handleDrag(
        event: MotionEvent,
        params: WindowManager.LayoutParams,
        card: View,
    ): Boolean {
        when (event.action) {
            MotionEvent.ACTION_DOWN -> {
                dragStartY = params.y
                dragStartTouch = event.rawY
                dragMoved = false
                return true
            }
            MotionEvent.ACTION_MOVE -> {
                val delta = dragStartTouch - event.rawY
                if (Math.abs(delta) > dp(6)) dragMoved = true
                if (delta > dp(36) && !expanded) {
                    setExpanded(true)
                } else if (delta < dp(8) && expanded) {
                    setExpanded(false)
                }
                params.y = clampY(dragStartY + delta.toInt(), card)
                windowManager?.updateViewLayout(card, params)
                return true
            }
            MotionEvent.ACTION_UP -> {
                if (!dragMoved) {
                    setExpanded(!expanded)
                    params.y = clampY(params.y, card)
                    windowManager?.updateViewLayout(card, params)
                }
                return true
            }
        }
        return false
    }

    private fun setExpanded(value: Boolean) {
        expanded = value
        bodyView?.maxLines = if (value) EXPANDED_LINES else COMPACT_LINES
    }

    /** Keeps the card above the navigation bar and below the top of the screen. */
    private fun clampY(proposed: Int, card: View): Int {
        val screen = resources.displayMetrics.heightPixels
        val cardHeight = if (card.height > 0) card.height else dp(180)
        val lowest = bottomInset()
        val highest = (screen * 0.55f).toInt() - cardHeight
        return proposed.coerceIn(lowest, maxOf(lowest, highest))
    }

    private fun bottomInset(): Int {
        val id = resources.getIdentifier("navigation_bar_height", "dimen", "android")
        val navBar = if (id > 0) resources.getDimensionPixelSize(id) else 0
        return navBar + dp(12)
    }

    private fun dp(value: Int): Int =
        (value * resources.displayMetrics.density).toInt()

    // ---- the transcription worker ------------------------------------------

    private fun startWorker() {
        if (engine != null) {
            dispatchNext()
            return
        }
        val loader = FlutterInjector.instance().flutterLoader()
        loader.startInitialization(applicationContext)
        loader.ensureInitializationComplete(applicationContext, null)

        val created = FlutterEngine(applicationContext)
        workerChannel = MethodChannel(created.dartExecutor.binaryMessenger, WORKER_CHANNEL)
            .also { channel ->
                channel.setMethodCallHandler { call, result ->
                    when (call.method) {
                        "ready" -> {
                            result.success(null)
                            dispatchNext()
                        }
                        "progress" -> {
                            setStatus(call.argument<String>("text").orEmpty())
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                }
            }
        created.dartExecutor.executeDartEntrypoint(
            DartExecutor.DartEntrypoint(loader.findAppBundlePath(), "shareWorkerMain"),
        )
        engine = created
    }

    private fun dispatchNext() {
        if (running) return
        val job = queue.removeFirstOrNull()
        if (job == null) {
            finishWork()
            return
        }
        val channel = workerChannel
        if (channel == null) {
            finishWork()
            return
        }
        running = true
        setStatus("جاري التفريغ…")
        channel.invokeMethod(
            "transcribe",
            mapOf("path" to job.path, "name" to job.name),
            object : MethodChannel.Result {
                override fun success(result: Any?) {
                    val map = result as? Map<*, *>
                    val text = (map?.get("text") as? String).orEmpty()
                    val error = map?.get("error") as? String
                    when {
                        text.isNotEmpty() -> {
                            setBody(text)
                            setStatus("")
                        }
                        !error.isNullOrEmpty() -> setStatus(error)
                        else -> setStatus("التفريغ ما كملش — افتح التطبيق")
                    }
                    afterJob(job)
                }

                override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) {
                    setStatus("فشل: ${errorMessage ?: errorCode}")
                    afterJob(job)
                }

                override fun notImplemented() {
                    setStatus("مش قادر أبدأ التفريغ")
                    afterJob(job)
                }
            },
        )
    }

    private fun afterJob(job: SharedJob) {
        File(job.path).delete()
        running = false
        dispatchNext()
    }

    private fun finishWork() {
        destroyEngine()
        // With no card on screen there is nothing left to show: end the
        // foreground service and its notification. With a card, keep it up
        // until the user closes it.
        if (root == null) stopSelf()
    }

    private fun destroyEngine() {
        engine?.destroy()
        engine = null
        workerChannel = null
    }

    private fun isBusy(): Boolean = running || queue.isNotEmpty()

    // ---- card contents -----------------------------------------------------

    private fun setBody(text: String) {
        bodyView?.text = text
        if (text.isEmpty()) {
            statusView?.text = rtlText("جاري التفريغ…")
        }
    }

    private fun setStatus(text: String) {
        statusView?.text = rtlText(text)
    }

    /**
     * Pins a view to right-to-left. Without this the platform guesses the
     * direction from the first character, which is what reversed the Arabic in
     * the card header.
     */
    private fun forceRtl(view: TextView) {
        view.textDirection = View.TEXT_DIRECTION_RTL
        view.textAlignment = View.TEXT_ALIGNMENT_VIEW_START
    }

    /**
     * Keeps digits, percentages and Latin fragments in their own left-to-right
     * run inside an Arabic line, so "45%" does not come out as "%45" and a
     * timestamp does not jump to the wrong end of the string.
     */
    private fun rtlText(text: String): String {
        if (text.isEmpty()) return text
        return Regex("[A-Za-z0-9][A-Za-z0-9.,:%/\\-]*").replace(text) { match ->
            "\u2066" + match.value + "\u2069"
        }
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
        expanded = false
    }

    companion object {
        const val EXTRA_TEXT = "text"
        const val EXTRA_PATHS = "paths"
        const val EXTRA_NAMES = "names"
        private const val CHANNEL_ID = "mofarregh_overlay"
        private const val NOTIFICATION_ID = 4711
        private const val WORKER_CHANNEL = "mofarregh/worker"
        private const val COMPACT_LINES = 3
        private const val EXPANDED_LINES = 14

        @Volatile
        private var instance: OverlayService? = null

        fun updateText(text: String) {
            instance?.setBody(text)
        }

        /**
         * Hides the card. A running transcription keeps going without it, so a
         * stray hide from the app never kills a job the user started by
         * sharing a file.
         */
        fun requestHide(context: Context) {
            val service = instance
            if (service != null && service.isBusy()) {
                service.removeOverlay()
            } else {
                context.stopService(Intent(context, OverlayService::class.java))
            }
        }
    }
}
