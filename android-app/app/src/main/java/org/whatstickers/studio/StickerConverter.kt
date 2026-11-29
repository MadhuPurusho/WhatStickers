package org.whatstickers.studio

import android.content.ContentResolver
import android.content.Context
import android.media.MediaMetadataRetriever
import com.arthenica.ffmpegkit.FFmpegKit
import com.arthenica.ffmpegkit.ReturnCode
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder

internal data class VideoSource(val file: File, val durationMs: Int)
internal data class StickerOutput(val sticker: File, val audio: File, val durationMs: Int, val isAnimated: Boolean)

internal class StickerConverter(private val context: Context) {
    private val mediaDirectory = File(context.cacheDir, "sticker")
    private val inputFile = File(context.cacheDir, "selected-video.mp4")
    private val outputWebp = File(mediaDirectory, "sticker.webp")
    private val outputOgg = File(mediaDirectory, "audio.ogg")

    suspend fun importVideo(uri: android.net.Uri): VideoSource = withContext(Dispatchers.IO) {
        inputFile.delete()
        val resolver: ContentResolver = context.contentResolver
        val input = resolver.openInputStream(uri) ?: throw IllegalArgumentException("Android could not open that video.")
        var copied = 0L
        try {
            input.use { source ->
                inputFile.outputStream().use { target ->
                    val buffer = ByteArray(DEFAULT_BUFFER_SIZE)
                    while (true) {
                        val count = source.read(buffer)
                        if (count < 0) break
                        copied += count
                        if (copied > MAX_INPUT_BYTES) throw IllegalArgumentException("Choose a video smaller than 512 MB.")
                        target.write(buffer, 0, count)
                    }
                }
            }
        } catch (error: Exception) {
            inputFile.delete()
            throw error
        }
        if (!inputFile.isFile || copied == 0L) throw IllegalArgumentException("The selected video is empty.")

        val metadata = MediaMetadataRetriever()
        try {
            metadata.setDataSource(inputFile.absolutePath)
            val duration = metadata.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull()
            if (duration == null || duration <= 0) throw IllegalArgumentException("Android could not read the video duration.")
            VideoSource(inputFile, duration.coerceAtMost(Int.MAX_VALUE.toLong()).toInt())
        } catch (error: Exception) {
            inputFile.delete()
            throw error
        } finally {
            metadata.release()
        }
    }

    suspend fun create(startMs: Int, requestedDurationMs: Int, onProgress: (String) -> Unit): StickerOutput = withContext(Dispatchers.IO) {
        require(inputFile.isFile && inputFile.length() > 0) { "Choose an MP4 first." }
        require(startMs >= 0 && requestedDurationMs in 1..MAX_DURATION_MS) { "Choose a clip no longer than 10 seconds." }
        mediaDirectory.deleteRecursively()
        check(mediaDirectory.mkdirs()) { "The temporary work folder could not be created." }

        val inputArgs = listOf("-protocol_whitelist", "file,pipe", "-ss", formatSeconds(startMs), "-i", inputFile.absolutePath)
        val presets = listOf(
            Preset(15, 512, 70),
            Preset(12, 384, 58),
            Preset(10, 320, 46),
            Preset(8, 256, 36),
            Preset(6, 192, 26),
        )
        var frameRate = presets.first().fps
        var completed = false
        for (preset in presets) {
            onProgress(if (completed) "Compressing the animation…" else "Making the animation…")
            outputWebp.delete()
            val filters = listOf(
                "fps=${preset.fps}:start_time=0:round=up",
                "scale=w='if(gte(dar,1),${preset.side},max(2,2*trunc(${preset.side}*dar/2)))':h='if(gte(dar,1),max(2,2*trunc(${preset.side}/dar/2)),${preset.side})'",
                "setsar=1",
                "format=yuva420p",
                "pad=512:512:(ow-iw)/2:(oh-ih)/2:color=black@0",
            ).joinToString(",")
            runFfmpeg(inputArgs + listOf(
                "-t", formatSeconds(requestedDurationMs), "-map", "0:V:0", "-map_metadata", "-1",
                "-vf", filters, "-an", "-c:v", "libwebp_anim", "-quality", preset.quality.toString(),
                "-compression_level", "4", "-loop", "0", outputWebp.absolutePath,
            ))
            if (outputWebp.isFile && outputWebp.length() in 1..MAX_STICKER_BYTES) {
                frameRate = preset.fps
                completed = true
                break
            }
            completed = true
        }
        if (!outputWebp.isFile || outputWebp.length() !in 1..MAX_STICKER_BYTES) {
            throw IllegalArgumentException("The animation could not fit the 500 KB sticker limit.")
        }

        val frameDurations = normalizeFrameTiming(outputWebp, frameRate, requestedDurationMs)
        val animated = frameDurations.isNotEmpty()
        val durationMs = frameDurations.sum().takeIf { it > 0 } ?: (1000 / frameRate)
        onProgress("Encoding the sound…")
        outputOgg.delete()
        runFfmpeg(inputArgs + listOf(
            "-t", formatSeconds(durationMs), "-map", "0:a:0", "-map_metadata", "-1",
            "-vn", "-af", "aresample=async=1:first_pts=0,apad", "-c:a", "libopus", "-ar", "48000",
            "-ac", "1", "-b:a", "64k", "-application", "audio", outputOgg.absolutePath,
        ), audioOnly = true)

        val oggHead = outputOgg.takeIf { it.isFile && it.length() in 1..MAX_AUDIO_BYTES }?.readBytes()
            ?: throw IllegalArgumentException("The sound track could not be encoded.")
        if (String(oggHead, 0, minOf(4, oggHead.size), Charsets.US_ASCII) != "OggS" ||
            !oggHead.take(100).toByteArray().toString(Charsets.ISO_8859_1).contains("OpusHead")) {
            throw IllegalArgumentException("The encoder did not produce Ogg Opus audio.")
        }
        StickerOutput(outputWebp, outputOgg, durationMs, animated)
    }

    suspend fun clear() = withContext(Dispatchers.IO) {
        inputFile.delete()
        mediaDirectory.deleteRecursively()
    }

    private fun runFfmpeg(arguments: List<String>, audioOnly: Boolean = false) {
        val result = FFmpegKit.executeWithArguments((listOf("-hide_banner", "-loglevel", "error", "-nostdin", "-y") + arguments).toTypedArray())
        if (!ReturnCode.isSuccess(result.returnCode)) {
            if (audioOnly) throw IllegalArgumentException("This MP4 needs a decodable audio track.")
            throw IllegalArgumentException("The selected MP4 could not be converted.")
        }
    }

    private fun normalizeFrameTiming(file: File, fps: Int, maxDurationMs: Int): List<Int> {
        val webp = file.readBytes()
        require(webp.size >= 12 && String(webp, 0, 4, Charsets.US_ASCII) == "RIFF" && String(webp, 8, 4, Charsets.US_ASCII) == "WEBP") {
            "The animation encoder did not produce WebP."
        }
        val durations = mutableListOf<Pair<Int, Int>>()
        var offset = 12
        while (offset + 8 <= webp.size) {
            val size = ByteBuffer.wrap(webp, offset + 4, 4).order(ByteOrder.LITTLE_ENDIAN).int.toLong() and 0xffff_ffffL
            val next = offset.toLong() + 8 + size + (size and 1L)
            require(next <= webp.size) { "The animation file is incomplete." }
            if (String(webp, offset, 4, Charsets.US_ASCII) == "ANMF") {
                require(size >= 16) { "The animation frame is incomplete." }
                val durationOffset = offset + 20
                val decoded = (webp[durationOffset].toInt() and 0xff) or
                    ((webp[durationOffset + 1].toInt() and 0xff) shl 8) or
                    ((webp[durationOffset + 2].toInt() and 0xff) shl 16)
                val duration = if (decoded == 0) maxOf(8, 1000 / fps) else maxOf(8, decoded)
                durations += durationOffset to duration
            }
            offset = next.toInt()
        }
        require(durations.size <= maxDurationMs) { "The video produced too many animation frames." }
        val totalDuration = durations.sumOf { it.second.toLong() }
        var remaining = maxDurationMs
        val normalized = durations.mapIndexed { index, (durationOffset, duration) ->
            val scaled = if (totalDuration <= maxDurationMs) duration else
                (duration.toLong() * maxDurationMs / totalDuration).toInt().coerceAtLeast(1)
            val maxForFrame = remaining - (durations.size - index - 1)
            val adjusted = minOf(scaled, maxForFrame).coerceAtLeast(1)
            webp[durationOffset] = adjusted.toByte()
            webp[durationOffset + 1] = (adjusted shr 8).toByte()
            webp[durationOffset + 2] = (adjusted shr 16).toByte()
            remaining -= adjusted
            adjusted
        }
        file.writeBytes(webp)
        return normalized
    }

    private fun formatSeconds(milliseconds: Int) = "%.3f".format(java.util.Locale.US, milliseconds / 1000.0)

    private data class Preset(val fps: Int, val side: Int, val quality: Int)

    companion object {
        const val MAX_DURATION_MS = 10_000
        private const val MAX_INPUT_BYTES = 512L * 1024 * 1024
        private const val MAX_STICKER_BYTES = 500_000L
        private const val MAX_AUDIO_BYTES = 1_000_000L
    }
}
