package org.whatstickers.studio

import android.os.Build
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.security.KeyStore
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey

internal class AndroidCredentialBridge {
    private val server = ServerSocket(0, 4, InetAddress.getByName("127.0.0.1"))
    private val clients = ThreadPoolExecutor(1, 1, 0, TimeUnit.MILLISECONDS, ArrayBlockingQueue(4))
    val tokenForNode = ByteArray(32).also(SecureRandom()::nextBytes).let {
        Base64.encodeToString(it, Base64.URL_SAFE or Base64.NO_WRAP or Base64.NO_PADDING)
    }
    val port: Int get() = server.localPort

    fun start() {
        Thread({
            while (!server.isClosed) {
                try {
                    val socket = server.accept()
                    try {
                        clients.execute { handle(socket) }
                    } catch (_: Exception) {
                        socket.close()
                    }
                } catch (_: Exception) {
                    if (!server.isClosed) Unit
                }
            }
        }, "whatstickers-keystore").apply { isDaemon = true; start() }
    }

    fun clearKey() = deleteKey()

    fun close() {
        server.close()
        clients.shutdownNow()
        Unit
    }

    private fun handle(socket: Socket) {
        socket.use { client ->
            client.soTimeout = 5_000
            try {
                val line = readFrame(client)
                val request = JSONObject(line)
                val provided = request.optString("token").toByteArray()
                if (!MessageDigest.isEqual(provided, tokenForNode.toByteArray())) {
                    writeResult(client, false, "Unauthorized.")
                    return
                }
                val value = request.optString("value")
                val result = when (request.optString("operation")) {
                    "encrypt" -> encrypt(value)
                    "decrypt" -> decrypt(value)
                    "clear" -> { deleteKey(); "ok" }
                    else -> throw IllegalArgumentException("Unsupported operation.")
                }
                writeResult(client, true, result)
            } catch (_: Exception) {
                runCatching { writeResult(client, false, "Credential storage failed.") }
            }
        }
    }

    private fun readFrame(socket: Socket): String {
        val bytes = ByteArrayOutputStream()
        while (bytes.size() <= MAX_FRAME_BYTES) {
            val next = socket.getInputStream().read()
            if (next < 0 || next == '\n'.code) break
            bytes.write(next)
        }
        if (bytes.size() > MAX_FRAME_BYTES) throw IllegalArgumentException("Request too large.")
        return bytes.toString(Charsets.UTF_8.name())
    }

    private fun writeResult(socket: Socket, ok: Boolean, value: String) {
        val bytes = JSONObject().put("ok", ok).put("value", value).toString().toByteArray(Charsets.UTF_8)
        socket.getOutputStream().apply { write(bytes); write('\n'.code); flush() }
    }

    private fun encrypt(plainText: String): String {
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, getOrCreateKey())
        cipher.updateAAD(AAD.toByteArray(Charsets.UTF_8))
        val encrypted = cipher.doFinal(plainText.toByteArray(Charsets.UTF_8))
        return "v1." + Base64.encodeToString(cipher.iv + encrypted, Base64.URL_SAFE or Base64.NO_WRAP or Base64.NO_PADDING)
    }

    private fun decrypt(encoded: String): String {
        if (!encoded.startsWith("v1.")) throw IllegalArgumentException("Unsupported encrypted session version.")
        val packed = Base64.decode(encoded.removePrefix("v1."), Base64.URL_SAFE or Base64.NO_WRAP or Base64.NO_PADDING)
        if (packed.size <= IV_BYTES + TAG_BYTES) throw IllegalArgumentException("Invalid encrypted session.")
        val iv = packed.copyOfRange(0, IV_BYTES)
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.DECRYPT_MODE, getOrCreateKey(), javax.crypto.spec.GCMParameterSpec(TAG_BITS, iv))
        cipher.updateAAD(AAD.toByteArray(Charsets.UTF_8))
        return String(cipher.doFinal(packed.copyOfRange(IV_BYTES, packed.size)), Charsets.UTF_8)
    }

    private fun getOrCreateKey(): SecretKey {
        val keyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (keyStore.getKey(KEY_ALIAS, null) as? SecretKey)?.let { return it }
        val builder = KeyGenParameterSpec.Builder(
            KEY_ALIAS,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
        ).setKeySize(256)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setRandomizedEncryptionRequired(true)
        if (Build.VERSION.SDK_INT >= 28) builder.setUnlockedDeviceRequired(true)
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").run {
            init(builder.build())
            generateKey()
        }
    }

    private fun deleteKey() {
        KeyStore.getInstance("AndroidKeyStore").apply { load(null) }.deleteEntry(KEY_ALIAS)
    }

    companion object {
        private const val KEY_ALIAS = "whatstickers.whatsapp.session.v1"
        private const val TRANSFORMATION = "AES/GCM/NoPadding"
        private const val AAD = "WhatStickers/WhatsAppSession/v1"
        private const val IV_BYTES = 12
        private const val TAG_BYTES = 16
        private const val TAG_BITS = 128
        private const val MAX_FRAME_BYTES = 8 * 1024 * 1024
    }
}
