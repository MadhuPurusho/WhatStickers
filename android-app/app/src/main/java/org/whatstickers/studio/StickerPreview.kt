package org.whatstickers.studio

import android.content.Context
import android.graphics.ImageDecoder
import android.graphics.drawable.AnimatedImageDrawable
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.widget.ImageView
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue

internal class StickerPreview(context: Context, output: StickerOutput) : AutoCloseable {
    val image = ImageView(context).apply {
        adjustViewBounds = true
        scaleType = ImageView.ScaleType.FIT_CENTER
        setImageDrawable(ImageDecoder.decodeDrawable(ImageDecoder.createSource(output.sticker)))
    }
    private val animation = image.drawable as? AnimatedImageDrawable
    private val player = MediaPlayer()
    var ready by mutableStateOf(false)
        private set
    var playing by mutableStateOf(false)
        private set
    var error by mutableStateOf(false)
        private set

    init {
        player.setAudioAttributes(
            AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_MEDIA)
                .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                .build(),
        )
        player.setDataSource(output.audio.absolutePath)
        player.setOnPreparedListener { ready = true }
        player.setOnCompletionListener {
            animation?.stop()
            playing = false
        }
        player.setOnErrorListener { _, _, _ -> error = true; playing = false; true }
        player.prepareAsync()
    }

    fun playOrPause() {
        if (!ready || error) return
        if (playing) {
            player.pause()
            animation?.stop()
            playing = false
        } else {
            player.seekTo(0)
            animation?.stop()
            animation?.start()
            player.start()
            playing = true
        }
    }

    override fun close() {
        animation?.stop()
        player.release()
    }
}
