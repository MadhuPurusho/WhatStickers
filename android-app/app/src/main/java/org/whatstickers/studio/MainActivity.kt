package org.whatstickers.studio

import android.graphics.Bitmap
import android.net.Uri
import android.os.Bundle
import android.view.WindowManager
import android.widget.VideoView
import androidx.activity.ComponentActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Slider
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.documentfile.provider.DocumentFile
import com.google.zxing.BarcodeFormat
import com.google.zxing.MultiFormatWriter
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.json.JSONObject
import java.util.Locale
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import androidx.core.view.WindowCompat

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        WindowCompat.setDecorFitsSystemWindows(window, false)
        val bridge = (application as WhatStickersApplication).bridge
        setContent {
            MaterialTheme(colorScheme = lightColorScheme(
                primary = Color(0xFF187B5A),
                onPrimary = Color.White,
                secondary = Color(0xFFF2B84B),
                background = Color(0xFFF3F1E8),
                surface = Color(0xFFFFFFFF),
            )) {
                Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
                    StickerStudio(bridge)
                }
            }
        }
    }
}

@Composable
private fun StickerStudio(bridge: NodeBridge) {
    val context = LocalContext.current
    val converter = remember { StickerConverter(context.applicationContext) }
    val scope = rememberCoroutineScope()
    var source by remember { mutableStateOf<VideoSource?>(null) }
    var output by remember { mutableStateOf<StickerOutput?>(null) }
    var startMs by remember { mutableIntStateOf(0) }
    var lengthMs by remember { mutableIntStateOf(10_000) }
    var work by remember { mutableStateOf<String?>(null) }
    var message by remember { mutableStateOf<String?>(null) }
    var status by remember { mutableStateOf(WhatsAppStatus()) }
    var askForget by remember { mutableStateOf(false) }
    var videoReady by remember { mutableStateOf(false) }
    var videoView by remember { mutableStateOf<VideoView?>(null) }

    val videoPicker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) scope.launch {
            work = "Copying the selected video into private app storage…"
            converter.clear()
            output = null
            videoReady = false
            try {
                source = converter.importVideo(uri)
                lengthMs = minOf(10_000, source?.durationMs ?: 10_000).coerceAtLeast(1)
                startMs = 0
                message = "Video copied to private app storage. It stays on this phone unless you send the sticker."
            } catch (error: Exception) {
                source = null
                message = error.message ?: "Could not open that MP4."
            } finally {
                work = null
            }
        }
    }
    val folderPicker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocumentTree()) { uri ->
        if (uri != null) {
            val readyOutput = output ?: return@rememberLauncherForActivityResult
            scope.launch {
                work = "Saving the sticker files…"
                try {
                    saveStickerFiles(context, uri, readyOutput)
                    message = "Saved sticker.webp and audio.ogg inside a new folder you chose."
                } catch (error: Exception) {
                    message = error.message ?: "Could not save the sticker files."
                } finally {
                    work = null
                }
            }
        }
    }

    LaunchedEffect(Unit) {
        while (true) {
            status = bridge.status()
            delay(900)
        }
    }

    val colors = MaterialTheme.colorScheme
    Column(
        Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing).verticalScroll(rememberScrollState()).padding(horizontal = 20.dp, vertical = 16.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text("WhatStickers", style = MaterialTheme.typography.headlineMedium, fontWeight = FontWeight.Bold, color = colors.primary)
            Text("Turn an MP4 into a sound sticker", style = MaterialTheme.typography.titleMedium)
            Text("Trim, preview, export, or send it to your WhatsApp Message yourself chat.", color = Color(0xFF565C57))
        }

        Card(colors = CardDefaults.cardColors(containerColor = Color(0xFFE7F1EA))) {
            Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Text("Private by design", fontWeight = FontWeight.SemiBold, color = colors.primary)
                Text("Media is processed on this phone. WhatsApp link data stays in app storage encrypted with Android Keystore. The app does not sync chat history or use analytics.")
            }
        }

        SectionTitle("1  ·  Choose and trim")
        OutlinedButton(onClick = { videoPicker.launch(arrayOf("video/mp4")) }, enabled = work == null, modifier = Modifier.fillMaxWidth()) {
            Text(if (source == null) "Choose an MP4" else "Choose a different MP4")
        }
        source?.let { selected ->
            val minClipMs = minOf(1_000, selected.durationMs).coerceAtLeast(1)
            val maxClipMs = minOf(10_000, selected.durationMs).coerceAtLeast(minClipMs)
            AndroidView(
                factory = { viewContext ->
                    VideoView(viewContext).apply {
                        tag = selected.file.absolutePath
                        setOnPreparedListener { videoReady = true }
                        setVideoURI(Uri.fromFile(selected.file))
                        videoView = this
                    }
                },
                update = { view ->
                    if (view.tag != selected.file.absolutePath) {
                        videoReady = false
                        view.tag = selected.file.absolutePath
                        view.setOnPreparedListener { videoReady = true }
                        view.setVideoURI(Uri.fromFile(selected.file))
                    }
                },
                modifier = Modifier.fillMaxWidth().height(220.dp),
            )
            Text("Start · ${formatTime(startMs)}", fontWeight = FontWeight.Medium)
            Slider(
                value = startMs.toFloat(),
                onValueChange = { startMs = it.toInt().coerceIn(0, maxOf(0, selected.durationMs - lengthMs)) },
                valueRange = 0f..maxOf(1, selected.durationMs - lengthMs).toFloat(),
                enabled = selected.durationMs > lengthMs,
            )
            Text("Clip length · ${"%.1f".format(Locale.US, lengthMs / 1000f)} sec · max 10 sec", fontWeight = FontWeight.Medium)
            Slider(
                value = lengthMs.toFloat(),
                onValueChange = {
                    lengthMs = it.toInt().coerceIn(minClipMs, maxClipMs)
                    startMs = startMs.coerceAtMost(maxOf(0, selected.durationMs - lengthMs))
                },
                valueRange = minClipMs.toFloat()..maxClipMs.toFloat(),
                enabled = maxClipMs > minClipMs,
            )
            OutlinedButton(
                onClick = {
                    val view = videoView ?: return@OutlinedButton
                    if (videoReady) {
                        view.seekTo(startMs)
                        view.start()
                        scope.launch {
                            val endsAt = startMs + lengthMs
                            val startDeadline = android.os.SystemClock.elapsedRealtime() + 1_000
                            while (!view.isPlaying && android.os.SystemClock.elapsedRealtime() < startDeadline) delay(50)
                            val endDeadline = android.os.SystemClock.elapsedRealtime() + lengthMs + 250
                            while (view.isPlaying && view.currentPosition < endsAt && android.os.SystemClock.elapsedRealtime() < endDeadline) delay(50)
                            view.pause()
                        }
                    }
                },
                enabled = videoReady,
                modifier = Modifier.fillMaxWidth(),
            ) { Text("Preview selected clip") }
            Button(
                onClick = {
                    scope.launch {
                        work = "Making the sticker…"
                        output = null
                        try {
                            output = converter.create(startMs, lengthMs) { stage -> scope.launch { work = stage } }
                            message = "Sticker created. Preview it, export the files, or send it to yourself."
                        } catch (error: Exception) {
                            message = error.message ?: "Could not create the sound sticker."
                        } finally {
                            work = null
                        }
                    }
                },
                enabled = source != null && work == null,
                modifier = Modifier.fillMaxWidth(),
            ) { Text("Create sound sticker") }
        }

        output?.let { result ->
            HorizontalDivider()
            SectionTitle("2  ·  Preview and export")
            val preview = remember(result) { StickerPreview(context, result) }
            DisposableEffect(preview) { onDispose { preview.close() } }
            AndroidView(factory = { preview.image }, modifier = Modifier.fillMaxWidth().height(230.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                OutlinedButton(onClick = preview::playOrPause, enabled = preview.ready && !preview.error) {
                    Text(if (preview.playing) "Pause preview" else "Play sound sticker")
                }
                Text("${result.durationMs / 1000f}s · ${if (result.isAnimated) "animated" else "still"}")
            }
            if (preview.error) Text("Audio preview is unavailable on this device.", color = Color(0xFF9B2C2C))
            OutlinedButton(onClick = { folderPicker.launch(null) }, enabled = work == null, modifier = Modifier.fillMaxWidth()) {
                Text("Export sticker files")
            }
            Text("Choose a folder. WhatStickers saves both files inside a new subfolder.", style = MaterialTheme.typography.bodySmall, color = Color(0xFF565C57))

        }

        HorizontalDivider()
        SectionTitle("3  ·  WhatsApp")
        Text(if (status.session) "A linked-device session is saved on this phone." else "Link this app as a WhatsApp companion device.")
        Button(
            onClick = { runAction(scope, { bridge.link() }, "Starting WhatsApp link…", { work = it }, { message = it }) },
            enabled = work == null && !status.busy,
            modifier = Modifier.fillMaxWidth(),
        ) { Text(if (status.session) "Reconnect linked device" else "Link device") }
        if (status.qr != null) {
            QrCard(status.qr!!)
            Text("On your phone: WhatsApp → Linked Devices → Link a device, then scan this code.")
        }
        if (status.error != null) Text(status.error!!, color = Color(0xFF9B2C2C))
        status.note?.let { Text(it, color = colors.primary) }
        Button(
            onClick = {
                output?.let { result ->
                    runAction(scope, { bridge.send(result.durationMs, result.isAnimated) }, "Sending to Message yourself…", { work = it }, { message = it })
                }
            },
            enabled = status.session && output != null && work == null && !status.busy,
            modifier = Modifier.fillMaxWidth(),
        ) { Text("Send to myself") }
        if (!status.session) Text("Link a device before sending.", style = MaterialTheme.typography.bodySmall)
        else if (output == null) Text("Create a sound sticker before sending.", style = MaterialTheme.typography.bodySmall)
        if (status.busy && status.phase in setOf("connecting", "waiting", "scan")) {
            OutlinedButton(
                onClick = { runAction(scope, { bridge.cancel() }, "Cancelling pairing…", { work = it }, { message = it }) },
                modifier = Modifier.fillMaxWidth(),
            ) { Text("Cancel pairing") }
        }
        if (status.session) {
            TextButton(onClick = { askForget = true }, enabled = !status.busy && work == null) { Text("Clear saved link") }
        }

        work?.let { label ->
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                CircularProgressIndicator(Modifier.size(22.dp), strokeWidth = 2.dp)
                Text(label)
            }
        }
        message?.let { Text(it, color = colors.primary) }
        Spacer(Modifier.height(8.dp))
    }

    if (askForget) {
        AlertDialog(
            onDismissRequest = { askForget = false },
            title = { Text("Clear the saved link?") },
            text = { Text("This removes the encrypted session from this phone. To fully unlink it, open WhatsApp → Linked Devices on your phone and log out WhatStickers.") },
            confirmButton = {
                TextButton(onClick = {
                    askForget = false
                    runAction(scope, { bridge.forget() }, "Clearing the saved link…", { work = it }, { message = it })
                    status = WhatsAppStatus()
                }) { Text("Clear link") }
            },
            dismissButton = { TextButton(onClick = { askForget = false }) { Text("Keep link") } },
        )
    }
}

@Composable
private fun SectionTitle(text: String) {
    Text(text, style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.SemiBold)
}

@Composable
private fun QrCard(value: String) {
    val bitmap = remember(value) { createQrBitmap(value) }
    Card(colors = CardDefaults.cardColors(containerColor = Color.White), shape = RoundedCornerShape(18.dp)) {
        Box(Modifier.fillMaxWidth().padding(16.dp), contentAlignment = Alignment.Center) {
            Image(bitmap.asImageBitmap(), contentDescription = "Temporary WhatsApp device pairing code", modifier = Modifier.size(250.dp))
        }
    }
}

private fun createQrBitmap(value: String): Bitmap {
    val matrix = MultiFormatWriter().encode(value, BarcodeFormat.QR_CODE, 360, 360)
    val pixels = IntArray(matrix.width * matrix.height) { index ->
        if (matrix[index % matrix.width, index / matrix.width]) android.graphics.Color.BLACK else android.graphics.Color.WHITE
    }
    return Bitmap.createBitmap(pixels, matrix.width, matrix.height, Bitmap.Config.ARGB_8888)
}

private fun runAction(
    scope: kotlinx.coroutines.CoroutineScope,
    action: suspend () -> JSONObject,
    busyText: String,
    setWork: (String?) -> Unit,
    setMessage: (String?) -> Unit,
) {
    scope.launch {
        setWork(busyText)
        setMessage(null)
        try {
            action()
        } catch (error: Exception) {
            setMessage(error.message ?: "The action could not be completed.")
        } finally {
            setWork(null)
        }
    }
}

private suspend fun saveStickerFiles(context: android.content.Context, treeUri: Uri, output: StickerOutput) = withContext(Dispatchers.IO) {
    val root = DocumentFile.fromTreeUri(context, treeUri) ?: throw IllegalStateException("Choose a writable folder.")
    val directory = root.createDirectory("WhatStickers-${System.currentTimeMillis()}")
        ?: throw IllegalStateException("Could not create the export folder.")
    try {
        val image = directory.createFile("image/webp", "sticker.webp") ?: throw IllegalStateException("Could not create the WebP file.")
        context.contentResolver.openOutputStream(image.uri, "w")?.use { target -> output.sticker.inputStream().use { it.copyTo(target) } }
            ?: throw IllegalStateException("Could not write the WebP file.")
        val audio = directory.createFile("audio/ogg", "audio.ogg") ?: throw IllegalStateException("Could not create the Ogg file.")
        context.contentResolver.openOutputStream(audio.uri, "w")?.use { target -> output.audio.inputStream().use { it.copyTo(target) } }
            ?: throw IllegalStateException("Could not write the Ogg file.")
    } catch (error: Exception) {
        directory.delete()
        throw error
    }
}

private fun formatTime(milliseconds: Int): String = "%.2f sec".format(Locale.US, milliseconds / 1000f)
