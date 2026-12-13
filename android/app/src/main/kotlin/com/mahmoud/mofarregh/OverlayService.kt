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
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.provider.Settings
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.widget.Button
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import android.widget.Toast
import java.io.File

/**
 * Two jobs in one service, because Android lets a share arrive with no activity
 * on screen at all:
 *
 *  - it runs the transcription of a file shared from another app, natively, so
 *    the user never sees the app itself;
 *  - it shows a bottom sheet over whatever app the user is in (typically
 *    WhatsApp right after sharing a voice note) with the state, then the text,
 *    with copy and close buttons.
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
    private var sheetHeight = 0
    private var dragStartY = 0f

    private val queue = ArrayDeque<SharedJob>()
    private var running = false
    private var transcriber: NativeTranscriber? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    private val watchdog = Runnable { transcriber?.cancel() }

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
            // The sheet is nice to have; the transcription runs either way, and
            // the notification is there when the overlay is not allowed.
            showSheet()
            setBody("")
            setStatus("جاري التفريغ…")
            dispatchNext()
            return START_NOT_STICKY
        }

        val text = intent?.getStringExtra(EXTRA_TEXT).orEmpty()
        if (!showSheet()) {
            if (isBusy()) return START_NOT_STICKY
            stopSelf()
            return START_NOT_STICKY
        }
        setBody(text)
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        instance = null
        mainHandler.removeCallbacks(watchdog)
        transcriber?.cancel()
        removeSheet()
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

    // ---- the bottom sheet --------------------------------------------------

    private fun showSheet(): Boolean {
        if (!Settings.canDrawOverlays(this)) return false
        if (root != null) return true

        val manager = getSystemService(Context.WINDOW_SERVICE) as WindowManager
        windowManager = manager
        val screenHeight = resources.displayMetrics.heightPixels
        sheetHeight = (screenHeight * 0.55f).toInt()

        val sheet = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            // The sheet speaks Arabic: right-to-left so the title, the status
            // and the buttons all sit where an Arabic reader expects them.
            layoutDirection = View.LAYOUT_DIRECTION_RTL
            setPadding(dp(20), dp(10), dp(20), dp(18))
            background = GradientDrawable().apply {
                cornerRadii = floatArrayOf(
                    dp(24).toFloat(), dp(24).toFloat(),
                    dp(24).toFloat(), dp(24).toFloat(),
                    0f, 0f,
                    0f, 0f,
                )
                setColor(Color.parseColor("#14181F"))
            }
        }

        val handle = View(this).apply {
            background = GradientDrawable().apply {
                cornerRadius = dp(3).toFloat()
                setColor(Color.parseColor("#3A4150"))
            }
        }
        val handleParams = LinearLayout.LayoutParams(dp(44), dp(5))
        handleParams.gravity = Gravity.CENTER_HORIZONTAL
        handleParams.topMargin = dp(4)
        sheet.addView(handle, handleParams)

        val header = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(0, dp(10), 0, dp(6))
        }
        header.addView(TextView(this).apply {
            text = "مُفرَّغ"
            setTextColor(Color.WHITE)
            textSize = 21f
            gravity = Gravity.CENTER_HORIZONTAL
            forceRtl(this)
        })
        statusView = TextView(this).apply {
            setTextColor(Color.parseColor("#7DD3C0"))
            textSize = 13f
            gravity = Gravity.CENTER_HORIZONTAL
            setPadding(0, dp(6), 0, 0)
            forceRtl(this)
        }
        header.addView(statusView)
        sheet.addView(header)

        bodyView = TextView(this).apply {
            setTextColor(Color.WHITE)
            textSize = 15f
            setTextIsSelectable(true)
            setLineSpacing(dp(4).toFloat(), 1f)
            // The transcript is Arabic, but it can start with a Latin word or a
            // number, so let the first strong character decide the direction.
            textDirection = View.TEXT_DIRECTION_FIRST_STRONG
            textAlignment = View.TEXT_ALIGNMENT_VIEW_START
        }
        val scroll = ScrollView(this).apply {
            isFillViewport = true
            addView(bodyView)
        }
        sheet.addView(
            scroll,
            LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 0, 1f),
        )

        val buttons = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            layoutDirection = View.LAYOUT_DIRECTION_RTL
            gravity = Gravity.CENTER
            setPadding(0, dp(10), 0, 0)
        }
        buttons.addView(Button(this).apply {
            text = "نسخ"
            setOnClickListener { copyBody() }
        })
        buttons.addView(Button(this).apply {
            text = "قفل"
            setOnClickListener { dismissSheet() }
        })
        sheet.addView(buttons)

        // Dragging the header down closes the sheet, like a real bottom sheet.
        header.setOnTouchListener { _, event -> handleDrag(event) }

        val type = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
        } else {
            @Suppress("DEPRECATION")
            WindowManager.LayoutParams.TYPE_PHONE
        }
        val params = WindowManager.LayoutParams(
            WindowManager.LayoutParams.MATCH_PARENT,
            sheetHeight,
            type,
            WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL or
                WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.BOTTOM or Gravity.START
            x = 0
            y = 0
        }

        return try {
            // Slide up from below the screen edge.
            sheet.translationY = sheetHeight.toFloat()
            manager.addView(sheet, params)
            sheet.animate().translationY(0f).setDuration(260).start()
            root = sheet
            true
        } catch (error: Exception) {
            root = null
            false
        }
    }

    private fun handleDrag(event: MotionEvent): Boolean {
        val view = root ?: return false
        when (event.action) {
            MotionEvent.ACTION_DOWN -> {
                dragStartY = event.rawY
                return true
            }
            MotionEvent.ACTION_MOVE -> {
                val delta = event.rawY - dragStartY
                view.translationY = maxOf(0f, delta)
                return true
            }
            MotionEvent.ACTION_UP -> {
                if (view.translationY > sheetHeight * 0.25f) {
                    dismissSheet()
                } else {
                    view.animate().translationY(0f).setDuration(180).start()
                }
                return true
            }
        }
        return false
    }

    /** Slides the sheet away. A running job keeps going without it. */
    private fun dismissSheet() {
        val view = root ?: return
        view.animate().translationY(sheetHeight.toFloat()).setDuration(200).start()
        mainHandler.postDelayed(
            {
                removeSheet()
                if (!isBusy()) stopSelf()
            },
            200,
        )
    }

    private fun removeSheet() {
        val view = root ?: return
        root = null
        try {
            windowManager?.removeView(view)
        } catch (error: Exception) {
            // Already detached.
        }
    }

    private fun dp(value: Int): Int = (value * resources.displayMetrics.density).toInt()

    // ---- the transcription worker ------------------------------------------

    private fun dispatchNext() {
        if (running) return
        val job = queue.removeFirstOrNull()
        if (job == null) {
            finishWork()
            return
        }
        running = true
        setStatus("جاري التفريغ…")

        val worker = NativeTranscriber(applicationContext) { text ->
            mainHandler.post { setStatus(text) }
        }
        transcriber = worker
        // A share must never sit on "جاري" forever: after this the request is
        // dropped and the sheet says what happened.
        mainHandler.postDelayed(watchdog, JOB_TIMEOUT_MS)

        Thread {
            try {
                val text = worker.transcribe(job.path, job.name)
                mainHandler.post {
                    mainHandler.removeCallbacks(watchdog)
                    setBody(text)
                    setStatus("")
                    afterJob(job)
                }
            } catch (error: TranscribeException) {
                mainHandler.post {
                    mainHandler.removeCallbacks(watchdog)
                    setError(error.message ?: "التفريغ ما كملش")
                    afterJob(job)
                }
            } catch (error: Exception) {
                mainHandler.post {
                    mainHandler.removeCallbacks(watchdog)
                    setError("خطأ غير متوقع: ${error.message ?: error.javaClass.simpleName}")
                    afterJob(job)
                }
            }
        }.start()
    }

    private fun afterJob(job: SharedJob) {
        File(job.path).delete()
        transcriber = null
        running = false
        dispatchNext()
    }

    private fun finishWork() {
        // With no sheet on screen there is nothing left to show: end the
        // foreground service and its notification. With a sheet, keep it up
        // until the user closes it.
        if (root == null) stopSelf()
    }

    private fun isBusy(): Boolean = running || queue.isNotEmpty()

    // ---- sheet contents ----------------------------------------------------

    private fun setBody(text: String) {
        bodyView?.text = text
        if (text.isEmpty()) {
            statusView?.setTextColor(Color.parseColor("#7DD3C0"))
            statusView?.text = rtlText("جاري التفريغ…")
        }
    }

    private fun setStatus(text: String) {
        statusView?.setTextColor(Color.parseColor("#7DD3C0"))
        statusView?.text = rtlText(text)
    }

    private fun setError(text: String) {
        statusView?.setTextColor(Color.parseColor("#F87171"))
        statusView?.text = rtlText(text)
    }

    /**
     * Pins a view to right-to-left. Without this the platform guesses the
     * direction from the first character, which is what reversed the Arabic in
     * the sheet header.
     */
    private fun forceRtl(view: TextView) {
        view.textDirection = View.TEXT_DIRECTION_RTL
        view.textAlignment = View.TEXT_ALIGNMENT_VIEW_START
    }

    /**
     * Keeps digits, percentages and Latin fragments in their own left-to-right
     * run inside an Arabic line, so "45%" does not come out as "%45".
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

    companion object {
        const val EXTRA_TEXT = "text"
        const val EXTRA_PATHS = "paths"
        const val EXTRA_NAMES = "names"
        private const val CHANNEL_ID = "mofarregh_overlay"
        private const val NOTIFICATION_ID = 4711
        private const val JOB_TIMEOUT_MS = 12L * 60 * 1000

        @Volatile
        private var instance: OverlayService? = null

        fun updateText(text: String) {
            instance?.setBody(text)
        }

        /**
         * Hides the sheet. A running transcription keeps going without it, so a
         * stray hide from the app never kills a job the user started by
         * sharing a file.
         */
        fun requestHide(context: Context) {
            val service = instance
            if (service != null && service.isBusy()) {
                service.dismissSheet()
            } else {
                context.stopService(Intent(context, OverlayService::class.java))
            }
        }
    }
}
