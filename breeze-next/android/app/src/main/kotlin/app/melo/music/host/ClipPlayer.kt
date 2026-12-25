package app.melo.music.host

import android.media.AudioAttributes
import android.media.MediaDataSource
import android.media.MediaPlayer

/** Plays one short sound from memory over the music. It asks for no audio focus, so the music goes on. */
class ClipPlayer(sound: ByteArray, volume: Float, onHeard: () -> Unit) {
    private var tell: (() -> Unit)? = onHeard
    private val player = MediaPlayer()

    init {
        player.setAudioAttributes(
            AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_MUSIC).build(),
        )
        player.setVolume(volume, volume)
        player.setOnPreparedListener { it.start(); told() }
        player.setOnErrorListener { _, _, _ -> told(); true }
        runCatching {
            player.setDataSource(object : MediaDataSource() {
                override fun getSize() = sound.size.toLong()
                override fun close() = Unit
                override fun readAt(position: Long, buffer: ByteArray, offset: Int, size: Int): Int {
                    if (position >= sound.size) return -1
                    val n = minOf(size, sound.size - position.toInt())
                    sound.copyInto(buffer, offset, position.toInt(), position.toInt() + n)
                    return n
                }
            })
            player.prepareAsync()
        }.onFailure { told() }
    }

    private fun told() { tell?.also { tell = null }?.invoke() }

    fun close() {
        told()
        player.release()
    }
}
