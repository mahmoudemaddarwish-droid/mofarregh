package com.mahmoud.mofarregh

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import java.io.File
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * The Gemini key the share service needs, kept where the service can read it
 * without starting a Dart engine.
 *
 * The app stores its own copy in the platform keystore through
 * flutter_secure_storage. This is a second, service-readable copy: encrypted
 * with an AES key that lives in the Android Keystore and never leaves it, so the
 * file on disk is useless on its own.
 */
object WorkerKeyStore {
    private const val ALIAS = "mofarregh_worker_key"
    private const val FILE_NAME = "worker_key.bin"
    private const val TRANSFORMATION = "AES/GCM/NoPadding"

    fun save(context: Context, value: String) {
        if (value.isBlank()) {
            clear(context)
            return
        }
        try {
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(Cipher.ENCRYPT_MODE, secretKey())
            val encrypted = cipher.doFinal(value.toByteArray(Charsets.UTF_8))
            val payload = ByteArray(1 + cipher.iv.size + encrypted.size)
            payload[0] = cipher.iv.size.toByte()
            System.arraycopy(cipher.iv, 0, payload, 1, cipher.iv.size)
            System.arraycopy(encrypted, 0, payload, 1 + cipher.iv.size, encrypted.size)
            file(context).writeBytes(payload)
        } catch (error: Exception) {
            // A key that cannot be stored here only means the share path asks
            // the user to open the app; it must not crash the app itself.
        }
    }

    fun read(context: Context): String {
        val stored = file(context)
        if (!stored.exists()) return ""
        return try {
            val payload = stored.readBytes()
            if (payload.size < 3) return ""
            val ivSize = payload[0].toInt()
            if (ivSize <= 0 || payload.size <= 1 + ivSize) return ""
            val iv = payload.copyOfRange(1, 1 + ivSize)
            val body = payload.copyOfRange(1 + ivSize, payload.size)
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(Cipher.DECRYPT_MODE, secretKey(), GCMParameterSpec(128, iv))
            String(cipher.doFinal(body), Charsets.UTF_8)
        } catch (error: Exception) {
            ""
        }
    }

    fun clear(context: Context) {
        file(context).delete()
    }

    private fun file(context: Context) = File(context.filesDir, FILE_NAME)

    private fun secretKey(): SecretKey {
        val keyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        val existing = keyStore.getEntry(ALIAS, null) as? KeyStore.SecretKeyEntry
        if (existing != null) return existing.secretKey

        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(
            KeyGenParameterSpec.Builder(
                ALIAS,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
            )
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .build(),
        )
        return generator.generateKey()
    }
}
