package app.melo.music.host

import android.content.Context
import android.net.Uri
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.ExoPlayer
import io.flutter.view.TextureRegistry
import java.io.File

/**
 * Plays one album's moving cover, silently and over and over, into a Flutter texture. Apart from the music:
 * it asks for no audio focus and has no session.
 */
@OptIn(UnstableApi::class)
class CoverPlayer(app: Context, private val texture: TextureRegistry.SurfaceProducer, file: File, onReady: (Boolean) -> Unit) {
    private var told = false
    private val player = ExoPlayer.Builder(app)
        .setLoadControl(DefaultLoadControl.Builder().setBufferDurationsMs(1000, 2000, 100, 100).build())
        .build()

    init {
        texture.setSize(SIDE, SIDE)
        texture.setCallback(object : TextureRegistry.SurfaceProducer.Callback {
            override fun onSurfaceAvailable() = player.setVideoSurface(texture.surface)
            override fun onSurfaceCleanup() = player.setVideoSurface(null)
        })
        player.trackSelectionParameters = player.trackSelectionParameters.buildUpon()
            .setTrackTypeDisabled(C.TRACK_TYPE_AUDIO, true).build()
        player.addListener(object : Player.Listener {
            override fun onRenderedFirstFrame() = tell(true)
            override fun onPlayerError(error: PlaybackException) = tell(false)
            private fun tell(ok: Boolean) { if (!told) { told = true; onReady(ok) } }
        })
        player.setVideoSurface(texture.surface)
        player.repeatMode = Player.REPEAT_MODE_ONE
        player.setMediaItem(MediaItem.fromUri(Uri.fromFile(file)))
        player.playWhenReady = true
        player.prepare()
    }

    val id: Long get() = texture.id()

    fun play(on: Boolean) { player.playWhenReady = on }

    fun close() {
        player.release()
        texture.release()
    }

    companion object {
        const val SIDE = 486

        /** Only clips Breeze itself saved. */
        fun allowed(file: File, home: File): Boolean =
            file.extension == "mp4" && file.canonicalPath.startsWith(home.canonicalPath + File.separator) && file.isFile
    }
}
