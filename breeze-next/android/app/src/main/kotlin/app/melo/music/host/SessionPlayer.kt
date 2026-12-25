package app.melo.music.host

import android.net.Uri
import android.os.Looper
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.common.SimpleBasePlayer
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture

/**
 * What Android's media controls see: Breeze's queue, not ExoPlayer's single stream. While the next
 * stream is looked up it reports "buffering", so the foreground service and notification stay up.
 */
class SessionPlayer : SimpleBasePlayer(Looper.getMainLooper()) {
    fun refresh() = invalidateState()

    override fun getState(): State {
        val s = PlaybackHub.snapshot
        val b = State.Builder()
        if (!s.hasTrack) {
            return b.setAvailableCommands(Player.Commands.Builder().add(Player.COMMAND_GET_TIMELINE).add(Player.COMMAND_GET_METADATA).build())
                .setPlaybackState(Player.STATE_IDLE).build()
        }
        val commands = Player.Commands.Builder().addAll(
            Player.COMMAND_PLAY_PAUSE, Player.COMMAND_STOP, Player.COMMAND_SEEK_IN_CURRENT_MEDIA_ITEM,
            Player.COMMAND_GET_CURRENT_MEDIA_ITEM, Player.COMMAND_GET_METADATA, Player.COMMAND_GET_TIMELINE,
        )
        if (s.canNext) commands.addAll(Player.COMMAND_SEEK_TO_NEXT, Player.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM)
        // Previous also restarts the current song, so it is always offered.
        commands.addAll(Player.COMMAND_SEEK_TO_PREVIOUS, Player.COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM)
        if (s.podcast) commands.addAll(Player.COMMAND_SEEK_BACK, Player.COMMAND_SEEK_FORWARD, Player.COMMAND_SET_SPEED_AND_PITCH)

        val items = ArrayList<MediaItemData>()
        items += item("previous", "", "", "", "", 0)
        items += item("current:${s.queueId.ifEmpty { s.id }}", s.title, s.artist, s.album, s.artwork, s.durationMs)
        if (s.canNext) items += item("next", s.nextTitle, s.nextArtist, "", "", 0)

        b.setAvailableCommands(commands.build())
            .setPlaylist(items).setCurrentMediaItemIndex(1)
            .setPlayWhenReady(s.intent, Player.PLAY_WHEN_READY_CHANGE_REASON_USER_REQUEST)
            .setPlaybackState(if (s.loading) Player.STATE_BUFFERING else Player.STATE_READY)
            .setPlaybackParameters(PlaybackParameters(s.speed))
            .setSeekBackIncrementMs(15_000).setSeekForwardIncrementMs(30_000)
            .setMaxSeekToPreviousPositionMs(Long.MAX_VALUE)
        val now = s.positionNow()
        b.setContentPositionMs(
            if (s.playing && !s.loading) PositionSupplier.getExtrapolating(now, s.speed) else PositionSupplier.getConstant(now),
        )
        return b.build()
    }

    private fun item(uid: String, title: String, artist: String, album: String, art: String, durationMs: Long): MediaItemData {
        val meta = MediaMetadata.Builder().setTitle(title.ifEmpty { null }).setArtist(artist.ifEmpty { null })
            .setAlbumTitle(album.ifEmpty { null }).setArtworkUri(art.ifEmpty { null }?.let(Uri::parse)).build()
        return MediaItemData.Builder(uid)
            .setMediaItem(MediaItem.Builder().setMediaId(uid).setMediaMetadata(meta).build())
            .setMediaMetadata(meta)
            .setDurationUs(if (durationMs > 0) durationMs * 1000 else C.TIME_UNSET)
            .setIsSeekable(durationMs > 0).build()
    }

    private fun send(name: String, args: Map<String, Any?> = emptyMap()): ListenableFuture<*> {
        PlaybackHub.command(name, args)
        return Futures.immediateVoidFuture()
    }

    override fun handleSetPlayWhenReady(playWhenReady: Boolean) = send(if (playWhenReady) "resume" else "pause")
    override fun handleStop() = send("pause")
    override fun handleRelease(): ListenableFuture<*> = Futures.immediateVoidFuture()
    override fun handleSetPlaybackParameters(playbackParameters: PlaybackParameters) =
        send("speed", mapOf("value" to playbackParameters.speed.toDouble()))

    override fun handleSeek(mediaItemIndex: Int, positionMs: Long, seekCommand: Int): ListenableFuture<*> = when (seekCommand) {
        Player.COMMAND_SEEK_TO_NEXT, Player.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM -> send("next")
        Player.COMMAND_SEEK_TO_PREVIOUS, Player.COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM -> send("previous")
        Player.COMMAND_SEEK_BACK -> send("seekDelta", mapOf("seconds" to -15))
        Player.COMMAND_SEEK_FORWARD -> send("seekDelta", mapOf("seconds" to 30))
        else -> send("seek", mapOf("ms" to if (positionMs == C.TIME_UNSET) 0L else positionMs))
    }
}
