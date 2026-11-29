package org.whatstickers.studio

import android.content.Context
import android.util.Base64
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.io.File
import java.net.HttpURLConnection
import java.net.Proxy
import java.net.URL
import java.security.SecureRandom

data class WhatsAppStatus(
    val session: Boolean = false,
    val phase: String = "idle",
    val qr: String? = null,
    val error: String? = null,
    val note: String? = null,
    val busy: Boolean = false,
)

class NodeBridge(context: Context) {
    private val app = context.applicationContext
    private val startupLock = Mutex()
    private val sessionFile = File(app.filesDir, "whatsapp/session.enc")
    private val sessionDir = File(app.filesDir, "whatsapp")
    private val mediaDir = File(app.cacheDir, "sticker")
    private val nodeProjectDir = File(app.filesDir, "node-runtime")
    private val readyFile = File(app.filesDir, "node-ready.port")
    @Volatile private var cryptoBridge: AndroidCredentialBridge? = null
    @Volatile private var apiPort: Int? = null
    @Volatile private var apiToken: String? = null
    @Volatile private var processExit: Int? = null
    @Volatile private var processFailed = false
    @Volatile private var processStarted = false

    suspend fun status(): WhatsAppStatus {
        val port = apiPort
        val token = apiToken
        if (port == null || token == null) {
            val failed = processFailed || processExit != null
            return WhatsAppStatus(
                session = sessionFile.isFile,
                phase = if (failed) "error" else "idle",
                error = if (failed) "The local WhatsApp service stopped. Restart the app and try again." else null,
            )
        }
        return try {
            val result = withContext(Dispatchers.IO) {
                requestBlocking(port, token, "GET", "/status", null)
            }
            WhatsAppStatus(
                session = result.optBoolean("session"),
                phase = result.optString("phase", "idle"),
                qr = result.optString("qr").takeIf { it.isNotEmpty() && it != "null" },
                error = result.optString("error").takeIf(String::isNotEmpty),
                note = result.optString("note").takeIf(String::isNotEmpty),
                busy = result.optBoolean("busy"),
            )
        } catch (_: Exception) {
            WhatsAppStatus(
                session = sessionFile.isFile,
                phase = if (processFailed || processExit != null) "error" else "starting",
                error = if (processFailed || processExit != null) "The local WhatsApp service stopped. Restart the app and try again." else null,
            )
        }
    }

    suspend fun link() = post("/link")

    suspend fun send(durationMs: Int, isAnimated: Boolean) = post(
        "/send",
        JSONObject()
            .put("sticker", "sticker.webp")
            .put("audio", "audio.ogg")
            .put("durationMs", durationMs)
            .put("isAnimated", isAnimated),
    )

    suspend fun cancel() = post("/cancel")

    suspend fun forget() = withContext(Dispatchers.IO) {
        val port = apiPort
        val token = apiToken
        if (port != null && token != null) {
            requestBlocking(port, token, "POST", "/forget", JSONObject())
        } else {
            if (sessionFile.exists() && !sessionFile.delete()) throw IllegalStateException("Could not clear the saved link.")
            val localCrypto = AndroidCredentialBridge()
            try { localCrypto.clearKey() } finally { localCrypto.close() }
            JSONObject().put("cleared", true)
        }
    }

    private suspend fun post(path: String, body: JSONObject? = JSONObject()) = withContext(Dispatchers.IO) {
        ensureStarted()
        requestBlocking(checkNotNull(apiPort), checkNotNull(apiToken), "POST", path, body)
    }

    private suspend fun ensureStarted() = startupLock.withLock {
        if (apiPort != null) return@withLock
        if (processStarted || processFailed || processExit != null) {
            throw IllegalStateException("Restart the app before using WhatsApp linking.")
        }

        sessionDir.mkdirs()
        mediaDir.mkdirs()
        readyFile.delete()
        copyAssetsRecursively("node-runtime", nodeProjectDir.apply {
            deleteRecursively()
            mkdirs()
        })

        val credentialBridge = AndroidCredentialBridge()
        credentialBridge.start()
        cryptoBridge = credentialBridge
        val newApiToken = randomToken()
        val main = File(nodeProjectDir, "main.mjs")
        val args = arrayOf(
            "node", main.absolutePath,
            "--api-token", newApiToken,
            "--crypto-port", credentialBridge.port.toString(),
            "--crypto-token", credentialBridge.tokenForNode,
            "--media-dir", mediaDir.absolutePath,
            "--ready-file", readyFile.absolutePath,
            "--session-dir", sessionDir.absolutePath,
        )
        processStarted = true
        Thread({
            try {
                processExit = NodeRuntime.startNode(args)
            } catch (_: Throwable) {
                processFailed = true
            }
        }, "whatstickers-node").apply { isDaemon = false; start() }

        repeat(120) {
            if (processFailed || processExit != null) throw IllegalStateException("The local WhatsApp service could not start.")
            val port = readyFile.takeIf(File::isFile)?.readText()?.trim()?.toIntOrNull()
            if (port != null && port in 1..65535) {
                apiPort = port
                apiToken = newApiToken
                return@withLock
            }
            Thread.sleep(250)
        }
        processFailed = true
        cryptoBridge?.close()
        cryptoBridge = null
        throw IllegalStateException("The local WhatsApp service did not become ready.")
    }

    private fun copyAssetsRecursively(assetPath: String, destination: File) {
        val children = app.assets.list(assetPath).orEmpty()
        if (children.isEmpty()) {
            destination.parentFile?.mkdirs()
            app.assets.open(assetPath).use { input -> destination.outputStream().use { output -> input.copyTo(output) } }
            return
        }
        destination.mkdirs()
        for (child in children) {
            require(child != "." && child != ".." && !child.contains('/'))
            copyAssetsRecursively("$assetPath/$child", File(destination, child))
        }
    }

    private fun requestBlocking(port: Int, token: String, method: String, path: String, body: JSONObject?): JSONObject {
        val connection = URL("http://127.0.0.1:$port$path").openConnection(Proxy.NO_PROXY) as HttpURLConnection
        try {
            connection.requestMethod = method
            connection.connectTimeout = 5_000
            connection.readTimeout = 15_000
            connection.setRequestProperty("Authorization", "Bearer $token")
            connection.setRequestProperty("Accept", "application/json")
            connection.setRequestProperty("Cache-Control", "no-store")
            if (body != null) {
                connection.doOutput = true
                connection.setRequestProperty("Content-Type", "application/json; charset=utf-8")
                connection.outputStream.use { it.write(body.toString().toByteArray(Charsets.UTF_8)) }
            }
            val code = connection.responseCode
            val stream = if (code in 200..299) connection.inputStream else connection.errorStream
            val response = stream?.bufferedReader(Charsets.UTF_8)?.use { it.readText() } ?: "{}"
            val result = JSONObject(response)
            if (code !in 200..299) throw IllegalStateException(result.optString("error", "The local WhatsApp service rejected the request."))
            return result
        } finally {
            connection.disconnect()
        }
    }

    private fun randomToken(): String = ByteArray(32).also(SecureRandom()::nextBytes).let {
        Base64.encodeToString(it, Base64.URL_SAFE or Base64.NO_WRAP or Base64.NO_PADDING)
    }
}
