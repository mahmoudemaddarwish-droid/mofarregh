package com.mahmoud.mofarregh

import android.content.Context
import android.media.MediaMetadataRetriever
import android.util.Base64
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.IOException
import java.io.RandomAccessFile
import java.net.HttpURLConnection
import java.net.URL
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.Random
import java.util.concurrent.atomic.AtomicBoolean

class TranscribeException(message: String) : Exception(message)

/** The server asked us to come back later (rate limit, temporary failure). */
class RetryableException(val userMessage: String) : Exception(userMessage)

/** What one generation call came back with. */
data class Generation(val text: String, val finishReason: String) {
    val truncated: Boolean get() = finishReason == "MAX_TOKENS"
}

/**
 * Transcribes one shared recording without any Dart engine: the whole job runs
 * here, in the foreground service, so it works even though the app never opens.
 *
 * Files up to 18 MB go inline in the request; bigger lectures go through the
 * Files API with a resumable upload in 8 MiB chunks. The result is written in
 * the same JSON the app's list reads, so the transcript shows up in the app
 * exactly like one made from inside it.
 */
class NativeTranscriber(
    private val context: Context,
    private val onProgress: (String) -> Unit,
) {
    private val cancelled = AtomicBoolean(false)

    @Volatile
    private var activeConnection: HttpURLConnection? = null

    private data class Settings(
        val engineId: String,
        val languageHint: String,
        val smartMode: Boolean,
    )

    /** Called by the watchdog: stops the request instead of leaving it hanging. */
    fun cancel() {
        cancelled.set(true)
        try {
            activeConnection?.disconnect()
        } catch (error: Exception) {
            // Already gone.
        }
    }

    fun transcribe(path: String, name: String): String {
        val settings = readSettings()
        if (settings.engineId != ENGINE_GEMINI) {
            throw TranscribeException(
                "مسار المشاركة بيدعم Gemini بس. افتح مُفرِّغ وغيّر المحرك، أو استخدم «تفريغ جديد».",
            )
        }

        val apiKey = WorkerKeyStore.read(context)
        if (apiKey.isBlank()) {
            // The service cannot read the app's secure storage, so this means
            // the app has not run since the key was saved (or there is no key
            // yet). Opening the app once syncs it.
            throw TranscribeException(
                "الخدمة مش لاقية المفتاح. افتح مُفرِّغ مرة واحدة وهو هيتزامن لوحده، " +
                    "ولو المفتاح مش محطوط أصلًا ضيفه من الإعدادات.",
            )
        }

        val source = File(path)
        if (!source.exists()) {
            throw TranscribeException("ملف الصوت مش موجود على الجهاز.")
        }
        if (source.length() == 0L) {
            throw TranscribeException("الملف فاضي (صفر بايت).")
        }

        val root = dataRoot()
        val audioDirectory = File(root, "audio").apply { mkdirs() }
        val transcriptsDirectory = File(root, "transcripts").apply { mkdirs() }

        val id = newId()
        val extension = resolveExtension(source, name)
        val audioFile = File(audioDirectory, "$id.$extension")

        onProgress("جاري تجهيز الملف…")
        source.copyTo(audioFile, overwrite = true)
        checkPlayable(audioFile)

        val record = JSONObject()
            .put("id", id)
            .put("title", name.substringBeforeLast('.', name))
            .put("sourceName", name)
            .put("bytes", audioFile.length())
            .put("createdAt", isoNow())
            .put("languageHint", settings.languageHint)
            .put("engineId", settings.engineId)
            .put("status", "uploading")
            .put("text", "")
            .put("audioPath", audioFile.absolutePath)
        saveRecord(transcriptsDirectory, record)

        try {
            val generation = run(apiKey, audioFile, settings)
            if (generation.text.isBlank()) throw TranscribeException(NO_SPEECH_MESSAGE)
            record.put("status", "done").put("text", generation.text)
            if (generation.truncated) record.put("error", TRUNCATED_NOTE)
            saveRecord(transcriptsDirectory, record)
            return generation.text
        } catch (error: Exception) {
            val message = when {
                cancelled.get() -> TIMEOUT_MESSAGE
                error is TranscribeException -> error.message ?: "فشل غير معروف"
                error is RetryableException -> error.userMessage
                error is java.net.UnknownHostException -> networkMessage(error)
                error is java.net.SocketTimeoutException -> TIMEOUT_MESSAGE
                error is java.io.IOException -> networkMessage(error)
                else -> "خطأ غير متوقع: ${error.message ?: error.javaClass.simpleName}"
            }
            record.put("status", "failed").put("error", message)
            saveRecord(transcriptsDirectory, record)
            throw TranscribeException(message)
        }
    }

    // ---- the request -------------------------------------------------------

    private fun run(apiKey: String, audio: File, settings: Settings): Generation {
        checkCancelled()
        val mimeType = mimeTypeFor(audio.extension)
        val size = audio.length()

        val audioPart: JSONObject = if (size <= INLINE_LIMIT_BYTES) {
            onProgress("جاري رفع الملف…")
            val bytes = audio.readBytes()
            val encoded = Base64.encodeToString(bytes, Base64.NO_WRAP)
            JSONObject().put(
                "inlineData",
                JSONObject().put("mimeType", mimeType).put("data", encoded),
            )
        } else {
            val uri = withRetry { upload(apiKey, audio, mimeType) }
            JSONObject().put(
                "fileData",
                JSONObject().put("mimeType", mimeType).put("fileUri", uri),
            )
        }

        onProgress("جاري التفريغ…")
        var generation = requestGeneration(apiKey, audioPart, settings)
        if (generation.text.isBlank()) {
            // Short WhatsApp voice notes sometimes come back with no text at
            // all. One more try, this time asking for the words outright.
            onProgress("بحاول تاني بمطالبة أوضح…")
            generation = requestGeneration(apiKey, audioPart, settings, prompt = RETRY_PROMPT)
        }
        return generation
    }

    /**
     * Asks for a verbatim transcript of every word, decoded greedily with a
     * high output limit so a long lecture is not cut short.
     *
     * The transcribe model may reject a text part or the output limit with a
     * 400. When that happens the request falls back once to the plain body
     * older versions sent, so a stricter API never breaks the share flow.
     */
    private fun requestGeneration(
        apiKey: String,
        audioPart: JSONObject,
        settings: Settings,
        prompt: String? = BASE_PROMPT,
    ): Generation {
        return try {
            withRetry { generate(apiKey, audioPart, settings, prompt, strict = true) }
        } catch (error: TranscribeException) {
            if (!error.message.orEmpty().startsWith("خطأ 400")) throw error
            withRetry { generate(apiKey, audioPart, settings, null, strict = false) }
        }
    }

    /**
     * A WhatsApp note that never recorded anything is not worth an upload: too
     * small to hold speech, or shorter than a second of audio.
     */
    private fun checkPlayable(audio: File) {
        if (audio.length() < MIN_BYTES) {
            throw TranscribeException(TINY_MESSAGE)
        }
        val duration = durationMillis(audio)
        if (duration in 1L..999L) {
            throw TranscribeException(TINY_MESSAGE)
        }
    }

    /** Best effort: 0 when the container cannot be read, which is not fatal. */
    private fun durationMillis(audio: File): Long {
        val retriever = MediaMetadataRetriever()
        return try {
            retriever.setDataSource(audio.absolutePath)
            val value = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)
            value?.toLongOrNull() ?: 0L
        } catch (error: Exception) {
            0L
        } finally {
            try {
                retriever.release()
            } catch (error: Exception) {
                // Nothing to release.
            }
        }
    }

    private fun upload(apiKey: String, audio: File, mimeType: String): String {
        val size = audio.length()
        val start = open("$BASE/upload/v1beta/files").apply {
            requestMethod = "POST"
            doOutput = true
            setRequestProperty("x-goog-api-key", apiKey)
            setRequestProperty("X-Goog-Upload-Protocol", "resumable")
            setRequestProperty("X-Goog-Upload-Command", "start")
            setRequestProperty("X-Goog-Upload-Header-Content-Length", size.toString())
            setRequestProperty("X-Goog-Upload-Header-Content-Type", mimeType)
            setRequestProperty("Content-Type", "application/json; charset=utf-8")
        }
        start.connect()
        val startBody = JSONObject()
            .put("file", JSONObject().put("display_name", audio.name))
            .toString()
        start.outputStream.use { it.write(startBody.toByteArray(Charsets.UTF_8)) }
        readBody(start)

        val uploadUrl = start.getHeaderField("X-Goog-Upload-URL")
        if (uploadUrl.isNullOrEmpty()) {
            throw TranscribeException("السيرفر ما رجّعش رابط الرفع. جرّب تاني.")
        }

        var offset = 0L
        while (offset < size) {
            checkCancelled()
            val length = minOf(CHUNK_BYTES, size - offset).toInt()
            val chunk = ByteArray(length)
            RandomAccessFile(audio, "r").use { file ->
                file.seek(offset)
                file.readFully(chunk)
            }
            val isLast = offset + length >= size

            val connection = open(uploadUrl).apply {
                requestMethod = "POST"
                doOutput = true
                setFixedLengthStreamingMode(length)
                setRequestProperty("X-Goog-Upload-Offset", offset.toString())
                setRequestProperty(
                    "X-Goog-Upload-Command",
                    if (isLast) "upload, finalize" else "upload",
                )
            }
            activeConnection = connection
            connection.connect()
            connection.outputStream.use { it.write(chunk) }
            val body = readBody(connection)
            offset += length
            onProgress("جاري الرفع ${offset * 100 / size}%")

            if (isLast) {
                val decoded = JSONObject(body)
                val file = decoded.optJSONObject("file") ?: decoded
                val uri = file.optString("uri")
                if (uri.isEmpty()) {
                    throw TranscribeException("الرفع خلص لكن مفيش رابط للملف.")
                }
                waitUntilReady(apiKey, file.optString("name"))
                return uri
            }
        }

        throw TranscribeException("الرفع ما كملش. جرّب تاني.")
    }

    /** A freshly uploaded file can still be processing; asking too early fails. */
    private fun waitUntilReady(apiKey: String, fileName: String) {
        if (fileName.isEmpty()) return
        repeat(30) {
            checkCancelled()
            val connection = open("$BASE/v1beta/$fileName").apply {
                requestMethod = "GET"
                connectTimeout = 15_000
                readTimeout = 30_000
                setRequestProperty("x-goog-api-key", apiKey)
            }
            val body = readBody(connection)
            val state = JSONObject(body).optString("state")
            if (state != "PROCESSING") return
            Thread.sleep(2_000)
        }
    }

    private fun generate(
        apiKey: String,
        audioPart: JSONObject,
        settings: Settings,
        prompt: String?,
        strict: Boolean,
    ): Generation {
        val transcriptionConfig = JSONObject()
            .put("mode", if (settings.smartMode) "SMART" else "VERBATIM")
        if (settings.languageHint != "auto") {
            transcriptionConfig.put("languageCodes", JSONArray().put(settings.languageHint))
        }
        val parts = JSONArray()
        if (prompt != null) parts.put(JSONObject().put("text", prompt))
        parts.put(audioPart)

        val generationConfig = JSONObject().put("audioTranscriptionConfig", transcriptionConfig)
        if (strict) {
            generationConfig.put("temperature", 0)
            generationConfig.put("maxOutputTokens", MAX_OUTPUT_TOKENS)
        }

        val body = JSONObject()
            .put(
                "contents",
                JSONArray().put(JSONObject().put("parts", parts)),
            )
            .put("generationConfig", generationConfig)

        val connection = open("$BASE/v1beta/models/$MODEL:generateContent").apply {
            requestMethod = "POST"
            doOutput = true
            readTimeout = 600_000
            setRequestProperty("x-goog-api-key", apiKey)
            setRequestProperty("Content-Type", "application/json; charset=utf-8")
        }
        activeConnection = connection
        connection.connect()
        connection.outputStream.use { it.write(body.toString().toByteArray(Charsets.UTF_8)) }
        return parseText(readBody(connection))
    }

    private fun parseText(raw: String): Generation {
        val decoded = try {
            JSONObject(raw)
        } catch (error: Exception) {
            throw TranscribeException("رد السيرفر مش مفهوم.")
        }
        val buffer = StringBuilder()
        var finishReason = ""
        val candidates = decoded.optJSONArray("candidates")
        if (candidates != null) {
            for (index in 0 until candidates.length()) {
                val candidate = candidates.optJSONObject(index) ?: continue
                if (finishReason.isEmpty()) {
                    finishReason = candidate.optString("finishReason")
                }
                val content = candidate.optJSONObject("content") ?: continue
                val parts = content.optJSONArray("parts") ?: continue
                for (partIndex in 0 until parts.length()) {
                    val part = parts.optJSONObject(partIndex) ?: continue
                    val text = part.optJSONObject("audioTranscription")?.optString("text")
                        ?: part.optString("text")
                    if (text.isNullOrBlank()) continue
                    if (buffer.isNotEmpty()) buffer.append(' ')
                    buffer.append(text.trim())
                }
            }
        }
        val text = buffer.toString().trim()
        if (text.isEmpty()) {
            val block = decoded.optJSONObject("promptFeedback")?.optString("blockReason")
            if (!block.isNullOrEmpty()) throw TranscribeException("الطلب اترفض: $block")
        }
        return Generation(text, finishReason)
    }

    // ---- retries -----------------------------------------------------------

    /**
     * DNS hiccups, a dropped connection or a slow mobile network are normal on
     * a phone, so the request is retried a couple of times before the sheet
     * shows anything. Server rejections (a bad key, an empty file) are not
     * retried: they will fail the same way every time.
     */
    private fun <T> withRetry(block: () -> T): T {
        var attempt = 0
        var networkError: Exception? = null
        var serverMessage: String? = null
        while (attempt < MAX_ATTEMPTS) {
            checkCancelled()
            try {
                return block()
            } catch (error: TranscribeException) {
                throw error
            } catch (error: RetryableException) {
                serverMessage = error.userMessage
            } catch (error: IOException) {
                networkError = error
            }
            attempt++
            if (attempt >= MAX_ATTEMPTS) break
            onProgress("الشبكة قطعت — بحاول تاني…")
            Thread.sleep(RETRY_DELAYS_MS[attempt - 1])
        }
        if (serverMessage != null) throw TranscribeException(serverMessage!!)
        throw TranscribeException(networkMessage(networkError))
    }

    private fun networkMessage(error: Exception?): String {
        return when (error) {
            is java.net.UnknownHostException ->
                "مفيش إنترنت أو الـDNS مش شغال — جرّب واي فاي تاني أو اقفل الـVPN."
            is java.net.SocketTimeoutException ->
                "الشبكة بطيئة ومردّتش في الوقت — جرّب تاني على شبكة أحسن."
            else -> "الشبكة قطعت أثناء الرفع — جرّب تاني."
        }
    }

    // ---- plumbing ----------------------------------------------------------

    private fun open(url: String): HttpURLConnection {
        return (URL(url).openConnection() as HttpURLConnection).apply {
            connectTimeout = 30_000
            readTimeout = 300_000
        }
    }

    private fun readBody(connection: HttpURLConnection): String {
        val code = connection.responseCode
        val stream = if (code in 200..299) connection.inputStream else connection.errorStream
        val body = stream?.bufferedReader()?.use { it.readText() }.orEmpty()
        if (code !in 200..299) {
            val message = describeHttpError(code, body)
            if (code == 429 || code >= 500) throw RetryableException(message)
            throw TranscribeException(message)
        }
        return body
    }

    private fun describeHttpError(code: Int, body: String): String {
        var detail = ""
        try {
            val decoded = JSONObject(body)
            detail = decoded.optJSONObject("error")?.optString("message")
                ?: decoded.optString("message")
                ?: ""
        } catch (error: Exception) {
            detail = ""
        }
        if (detail.length > 300) detail = detail.substring(0, 300) + "…"
        val hint = when {
            code == 400 && Regex("api[\\s_-]?key|permission|unauthori[sz]ed|credential", RegexOption.IGNORE_CASE).containsMatchIn(detail) ->
                " (المفتاح مرفوض أو الصلاحية ناقصة)"
            code == 400 -> " (طلب غير صحيح)"
            code == 401 || code == 403 -> " (المفتاح مرفوض أو الصلاحية ناقصة)"
            code == 413 -> " (الملف أكبر من المسموح)"
            code == 429 -> " (تجاوزت حد الاستخدام، استنى شوية)"
            code >= 500 -> " (مشكلة عند الخدمة نفسها، جرّب تاني بعد شوية)"
            else -> ""
        }
        return "خطأ $code$hint" + if (detail.isBlank()) "" else ": $detail"
    }

    private fun checkCancelled() {
        if (cancelled.get()) throw TranscribeException(TIMEOUT_MESSAGE)
    }

    private fun readSettings(): Settings {
        val file = File(dataRoot(), "settings.json")
        if (!file.exists()) {
            return Settings(ENGINE_GEMINI, "auto", false)
        }
        return try {
            val json = JSONObject(file.readText())
            Settings(
                json.optString("engineId", ENGINE_GEMINI),
                json.optString("languageHint", "auto"),
                json.optBoolean("smartMode", false),
            )
        } catch (error: Exception) {
            Settings(ENGINE_GEMINI, "auto", false)
        }
    }

    /**
     * Where the app keeps its transcripts. The app writes this path on startup
     * so the service never has to guess at Flutter's storage layout.
     */
    private fun dataRoot(): File {
        val stored = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getString(KEY_DATA_ROOT, null)
        if (!stored.isNullOrEmpty()) return File(stored)
        return File(context.getDir("flutter", Context.MODE_PRIVATE), "mofarregh")
    }

    private fun saveRecord(directory: File, record: JSONObject) {
        val target = File(directory, "${record.optString("id")}.json")
        val temp = File(directory, "${record.optString("id")}.json.tmp")
        temp.writeText(record.toString())
        temp.renameTo(target)
    }

    private fun resolveExtension(source: File, name: String): String {
        val fromName = name.substringAfterLast('.', "").lowercase(Locale.US)
        if (fromName in KNOWN_EXTENSIONS) {
            return if (fromName == "opus") "ogg" else fromName
        }
        return try {
            val header = ByteArray(16)
            val read = source.inputStream().use { it.read(header) }
            sniff(header, read) ?: "mp3"
        } catch (error: Exception) {
            "mp3"
        }
    }

    private fun sniff(header: ByteArray, read: Int): String? {
        if (read < 12) return null
        fun startsWith(ascii: String): Boolean {
            for (index in ascii.indices) {
                if (header[index] != ascii[index].code.toByte()) return false
            }
            return true
        }
        if (startsWith("OggS")) return "ogg"
        if (startsWith("RIFF")) return "wav"
        if (startsWith("ID3")) return "mp3"
        if (startsWith("fLaC")) return "flac"
        if (header[0] == 0xFF.toByte() && (header[1].toInt() and 0xE0) == 0xE0) return "mp3"
        if (header[4] == 'f'.code.toByte() && header[5] == 't'.code.toByte() &&
            header[6] == 'y'.code.toByte() && header[7] == 'p'.code.toByte()
        ) {
            return "m4a"
        }
        if (header[0] == 0x1A.toByte() && header[1] == 0x45.toByte() &&
            header[2] == 0xDF.toByte() && header[3] == 0xA3.toByte()
        ) {
            return "webm"
        }
        return null
    }

    private fun mimeTypeFor(extension: String): String {
        return when (extension.lowercase(Locale.US)) {
            "mp3", "mpga" -> "audio/mp3"
            "m4a" -> "audio/m4a"
            "wav" -> "audio/wav"
            "ogg", "opus" -> "audio/ogg"
            "flac" -> "audio/flac"
            "aac" -> "audio/aac"
            "webm" -> "video/webm"
            "mp4", "m4v" -> "video/mp4"
            "mpeg", "mpg" -> "video/mpeg"
            else -> "audio/mp3"
        }
    }

    private fun isoNow(): String =
        SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS", Locale.US).format(Date())

    private fun newId(): String {
        val random = Random()
        val suffix = (1..4).joinToString("") {
            Integer.toHexString(random.nextInt(0x10000)).padStart(4, '0')
        }
        return java.lang.Long.toString(System.currentTimeMillis(), 36) + "-" + suffix
    }

    companion object {
        const val TIMEOUT_MESSAGE = "خد وقت أطول من المتوقع — التفريغ ما كملش. جرّب تاني."
        const val NO_SPEECH_MESSAGE =
            "المقطع ده مش طالع منه كلام واضح — جرّب ترفعه من التطبيق، أو اتأكد إن الصوت مسموع فيه."
        const val TINY_MESSAGE = "الملف صغير جدًا (أقل من ٣ كيلو) — غالبًا مش فيه تسجيل."
        private const val MIN_BYTES = 3 * 1024
        private const val MAX_OUTPUT_TOKENS = 65536
        const val TRUNCATED_NOTE =
            "النص ممكن يكون ناقص: الرد وصل للحد الأقصى للطول. جرّب تقصّ الملف لجزئين."
        private const val BASE_PROMPT =
            "فرّغ كل الكلام الموجود في الملف حرفيًا، بكلمات المتحدث نفسه، " +
                "بالعامية المصرية زي ما اتقالت، من غير تلخيص ولا حذف ولا تصحيح لغوي. " +
                "متسيبش أي جملة."
        private const val RETRY_PROMPT =
            "فرّغ الكلام اللي في الملف الصوتي ده حرفيًا. لو مفيش كلام مسموع اكتب: [مفيش كلام]"

        private const val BASE = "https://generativelanguage.googleapis.com"
        private const val MODEL = "gemini-transcribe-1"
        private const val ENGINE_GEMINI = "gemini"
        private const val INLINE_LIMIT_BYTES = 18L * 1024 * 1024
        private const val MAX_ATTEMPTS = 3
        private val RETRY_DELAYS_MS = longArrayOf(1_500, 4_000)
        private const val CHUNK_BYTES = 8L * 1024 * 1024
        private const val PREFS = "share_permissions"
        const val KEY_DATA_ROOT = "data_root"

        private val KNOWN_EXTENSIONS = setOf(
            "mp3", "m4a", "wav", "ogg", "opus", "flac", "aac", "amr",
            "webm", "mp4", "mpeg", "mpga",
        )
    }
}
