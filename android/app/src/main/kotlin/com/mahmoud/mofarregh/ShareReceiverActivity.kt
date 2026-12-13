package com.mahmoud.mofarregh

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.OpenableColumns
import java.io.File

/**
 * The share target, and deliberately not a screen.
 *
 * When a voice note is shared from WhatsApp the user is in the middle of a
 * chat, so nothing here draws the app: the window is transparent, the shared
 * file is copied into the app cache on a background thread, the transcription
 * service takes over, and this activity closes itself. The floating card is the
 * only thing that appears.
 */
class ShareReceiverActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // A rotation or a rebuild must not copy the file twice.
        if (savedInstanceState != null) {
            finish()
            return
        }

        val uris = collectUris(intent)
        if (uris.isEmpty()) {
            finish()
            return
        }

        Thread {
            val paths = ArrayList<String>()
            val names = ArrayList<String>()
            for (uri in uris) {
                val copied = copyUri(uri) ?: continue
                paths.add(copied.first)
                names.add(copied.second)
            }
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
            runOnUiThread { finish() }
        }.start()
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
}
